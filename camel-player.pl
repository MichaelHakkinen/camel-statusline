#!/usr/bin/env perl
# Smooth camel player (30 fps walking).
# - Walking frames are composited here, from the sprite files and the sky colours
#   of every column, and cached: each frame is built once per sky, then replayed.
# - Each frame only sends the rows that changed since the previous one.
# - Frames are wrapped in synchronized output (no tearing), drawn with absolute
#   cursor positions (no scrolling), with line wrap off (no broken rows).
# - Standing / lying / sleeping frames come from the bash renderer
#   (camel-render.sh), cached per step of their repeating cycle.
use strict; use warnings;
use Time::HiRes qw(time);
use IPC::Open2;

my $dir = ($ENV{CAMEL_DIR} // "$ENV{HOME}/.claude/camel");
my ($CW, $CH, $SPEED, $SUB, $WAKE) = (40, 16, 10, 3, 1200);   # CH: 14-row camel + 2 rows headroom
my $FPS = $SPEED * $SUB;                                   # 30 frames per second while walking
my ($RST, $BOLD, $DIM, $GRN) = ("\e[0m", "\e[1m", "\e[2m", "\e[38;2;120;200;110m");
my ($SYN, $SYF) = ("\e[?2026h", "\e[?2026l");              # synchronized output on/off
my $SANDC = "228;192;132";

my $pid = open2(my $from, my $to, 'bash', "$dir/camel-render.sh") or die "renderer";
binmode $from; binmode $to; binmode STDOUT;
my $old = select $to; $| = 1; select $old;

sub ask {                       # ask(line) -> (header fields..., body)
  print $to "$_[0]\n";
  my $h = <$from>; defined $h or die "renderer stopped\n";
  chomp $h; my @f = split / /, $h;
  my ($len, $body) = ($f[0], '');
  while (length($body) < $len) { my $n = read($from, $body, $len - length($body), length($body)); last unless $n; }
  return (@f, $body);
}
sub out { syswrite STDOUT, $_[0] if length $_[0] }

# ------------------------------------------------------------ terminal size
my %TIOCGWINSZ = (linux => 0x5413, msys => 0x5401, cygwin => 0x5401, darwin => 0x40087468, freebsd => 0x40087468);
my ($resized, $stty_cols) = (1, 0);
$SIG{WINCH} = sub { $resized = 1; $stty_cols = 0 };
sub cols {
  return $ENV{CAMEL_COLS} if $ENV{CAMEL_COLS};
  my $req = $TIOCGWINSZ{$^O};
  if (defined $req) { my $ws = "\0" x 8; if (ioctl(STDOUT, $req, $ws)) { my (undef, $c) = unpack('S2', $ws); return $c if $c > 0 && $c < 5000 } }
  if (!$stty_cols) {                                       # no ioctl here: ask stty (only at start / on resize)
    my $s = `stty size < /dev/tty 2>/dev/null` // ''; ($stty_cols) = $s =~ /\d+\s+(\d+)/;
    $stty_cols ||= `tput cols 2>/dev/null` || $ENV{COLUMNS} || 100; $stty_cols += 0;
  }
  return $stty_cols;
}

my $done = 0;
sub finish { return if $done++; out("$SYF\e[?7h\e[?25h\e[?1049l$RST"); print $to "Q\n"; close $to; waitpid($pid, 0); exit 0 }
$SIG{INT} = $SIG{TERM} = $SIG{HUP} = \&finish;
END { finish() }
out("\e[?1049h\e[2J\e[?25l\e[?7l");                        # own screen, no cursor, no line wrap

# ------------------------------------------------------------------ sprites
my %SPR;
sub sprite {                     # sprite(name) -> { w, h, rows => [ [ [type, fg, bg], ... ], ... ] }
  my $n = shift; return $SPR{$n} if $SPR{$n};
  my $sp = { w => 0, h => 0, rows => [] };
  open my $fh, '<:raw', "$dir/sprites/$n.sh" or die "sprite $n";
  while (my $l = <$fh>) {
    if ($l =~ /^SW_\Q$n\E=(\d+); SH_\Q$n\E=(\d+)/) { ($sp->{w}, $sp->{h}) = ($1, $2); next }
    next unless $l =~ /^S_\Q$n\E_(\d+)=\((.*)\)\s*$/;
    my ($r, $list, @cells) = ($1, $2);
    while ($list =~ /\$'([^']*)'/g) {
      my $c = $1;
      if ($c eq '!') { push @cells, [0] }
      elsif ($c =~ /38;2;(\d+;\d+;\d+);48;2;(\d+;\d+;\d+)m/) { push @cells, [3, $1, $2] }
      elsif ($c =~ /38;2;(\d+;\d+;\d+)m\@/) { push @cells, [1, $1] }
      elsif ($c =~ /38;2;(\d+;\d+;\d+)m\+/) { push @cells, [2, $1] }
      else { push @cells, [0] }
    }
    $sp->{rows}[$r] = \@cells;
  }
  close $fh;
  return $SPR{$n} = $sp;
}

# --------------------------------------------------- sky colours per column
my (%SKY, @SANDT, @SANDB, $SANDP, @SKYPX, $skyid, @TWC);
my ($track, $sid, $nsub, $skykey, $skyv) = (0, 'default', 0, '', 'S');
sub load_sky {                   # once per sky (every 10 min, or on resize)
  my $id = "$skykey|$track";
  return if defined $skyid && $skyid eq $id;
  my (undef, $body) = ask("K " . int(time * 1000) . " $track $nsub - $sid");
  %SKY = ();
  for my $l (split /\n/, $body) {
    my @f = split / /, $l; my $k = shift @f;
    if ($k eq 'S' || $k eq 'T') { my $r = shift @f; $SKY{$k}[$r] = \@f }   # top0 bot0 top1 bot1 ...
    elsif ($k eq 'G') { @SANDT = @f } elsif ($k eq 'B') { @SANDB = @f }
    elsif ($k eq 'P') { $SANDP = $f[0] } elsif ($k eq 'X') { @SKYPX = @f }
  }
  @TWC = ();                                              # star cells that twinkle (differ S/T)
  for my $r (0 .. $CH - 1) {
    for my $c (0 .. $track - 1) {
      push @TWC, [$r, $c] if $SKY{S}[$r][2*$c] ne $SKY{T}[$r][2*$c] || $SKY{S}[$r][2*$c+1] ne $SKY{T}[$r][2*$c+1];
    }
  }
  $skyid = $id;
}

# -------------------------------------------------------- walking compositor
# A frame index f (0 .. N-1, N = (track + CW) * SUB) fully determines the picture.
my @SUBT;                        # start times (ms) of the babies on screen, oldest first (ended helpers' babies included until they leave)
my @EFF; my ($esig, $nlive, $glide_t, $glide_k) = ('', 0, 0, 0);   # babies: {k file, sp start ms, g ended?}; live helper count; gap-closing glide
sub walk_parts {                 # walk_parts(s, f [, ms]): with ms, babies that just started walk in from the left
  my ($s, $f, $ms) = @_;
  my $xc = int($f / $SUB); my $sub = $f % $SUB; my $x = $xc - $CW;
  my $li = ($xc * $SUB + $sub) % 24; my $bi = int(($xc * $SUB + $sub) / 2) % 12;
  my $loop = $track + $CW;
  my $nb = $nsub > 3 ? 3 : $nsub;
  $nb-- while $nb > 0 && $track <= 22 * $nb + 2;           # only as many as fit in the loop
  my ($prev, $ent, @b) = ($x + 1, 0);
  for my $i (1 .. $nb) {
    my $slot = $prev - 22; my ($bx, $bf) = ($slot, "BB$bi");
    my $sp = $SUBT[$i - 1] // 0;
    my $dt = (defined $ms && $sp > 0) ? $ms - $sp : undef; $dt = 0 if defined $dt && $dt < 0;
    if (defined $ms && $glide_t && $i == $glide_k) {         # the baby behind a baby that just left closes the gap
      my $off = 22 - int(($ms - $glide_t) * 25 / 1000);
      if ($off > 0) { $slot -= $off; $bx = $slot; $ent = 1 }
    }
    if ($slot < -39) {          # behind the left edge: the baby is still leaving on the right (caravan loop)
      if (!defined $dt || $dt * $SPEED > $xc * 1000) { $slot += $loop; $bx = $slot }
      else { $ent = 1 }         # it started during this lap: it walks in from the left, drawn live
    }
    if (defined $dt) {
      my $ex = -20 + int($dt * 25 / 1000);
      if ($ex < $slot) { ($bx, $bf, $ent) = ($ex, "BB" . (int($dt * 75 / 2000) % 12), 1) }
    }
    push @b, [$bf, $bx]; $prev = $bx;
  }
  my @bxs = map { $_->[1] } @b;
  my @spr = reverse @b;
  push @spr, [($s eq 'tool' ? 'HH' : 'WW') . $li, $x];
  my @puff;
  if ($s eq 'tool') {
    my $p = $xc % 3;
    push @puff, [$CH - 1, $x - 2 - $p, '.'] if $x - 2 - $p >= 0;
    push @puff, [$CH - 2, $x - 1, "'"] if $x - 1 >= 0 && $p != 1;
  }
  my ($lo, $hi) = ($x, $x + $CW);                          # columns the family covers (babies may be on either side)
  for (@b) { $lo = $_->[1] if $_->[1] < $lo; $hi = $_->[1] + 20 if $_->[1] + 20 > $hi }
  return ($x, \@spr, \@puff, $x + 6, $lo, $ent, $hi, \@bxs);
}

sub emit_cells {                 # cells -> string, colour codes only where they change
  my ($cells) = @_; my ($o, $cf, $cb) = ('', '', '');
  for my $c (@$cells) {
    my ($fg, $bg, $ch) = @$c;
    if ($fg ne $cf && $bg ne $cb) { $o .= "\e[38;2;$fg;48;2;${bg}m" }
    elsif ($fg ne $cf) { $o .= "\e[38;2;${fg}m" }
    elsif ($bg ne $cb) { $o .= "\e[48;2;${bg}m" }
    ($cf, $cb) = ($fg, $bg); $o .= $ch;
  }
  return $o . $RST;
}

sub walk_rows {                  # walk_rows(s, sv, f, A, B [, ms]) -> [row strings 0..CH] for columns A..B-1
  my ($s, $sv, $f, $A, $B, $ms) = @_;
  my ($x, $spr, $puff, $fp) = walk_parts($s, $f, $ms);
  my $sk = $SKY{$sv}; my $ss = $SKY{S};
  my @rows;
  for my $r (0 .. $CH - 1) {
    my $sr = $sk->[$r]; my $srs = $ss->[$r];
    my @cells = map { [$sr->[2*$_], $sr->[2*$_+1], "\xe2\x96\x80"] } $A .. $B - 1;
    my %covered;
    for my $sp (@$spr) {
      my ($nm, $sx) = @$sp; my $S = sprite($nm); my $off = $CH - $S->{h};
      next if $r < $off;
      my $cr = $S->{rows}[$r - $off];
      for my $i (0 .. $S->{w} - 1) {
        my $c = $sx + $i; next if $c < $A || $c >= $B;
        $covered{$c} = 1;
        my $cl = $cr->[$i]; my $t = $cl->[0];
        next if $t == 0;                                   # see-through: the sky stays
        if ($t == 3) { $cells[$c - $A] = [$cl->[1], $cl->[2], "\xe2\x96\x80"] }
        elsif ($t == 1) { $cells[$c - $A] = [$cl->[1], $srs->[2*$c+1], "\xe2\x96\x80"] }
        else { $cells[$c - $A] = [$cl->[1], $srs->[2*$c], "\xe2\x96\x84"] }
      }
    }
    for my $pf (@$puff) {
      my ($pr, $pc, $ch) = @$pf;
      next if $pr != $r || $pc < $A || $pc >= $B || $covered{$pc};
      $cells[$pc - $A] = [$SANDC, $SKYPX[2*$r+1], $ch];
    }
    push @rows, "\e[" . ($r + 1) . ";" . ($A + 1) . "H" . emit_cells(\@cells);
  }
  my $g = $fp; $g = $A if $g < $A; $g = $B if $g > $B;     # sand with hoof prints up to fp
  my @gc = map { [ (($_ % 6 == 1 || $_ % 6 == 2) && $_ < $g) ? $SANDP : $SANDT[$_], $SANDB[$_], "\xe2\x96\x80" ] } $A .. $B - 1;
  push @rows, "\e[" . ($CH + 1) . ";" . ($A + 1) . "H" . emit_cells(\@gc);
  return \@rows;
}

sub region {                     # columns redrawn for frame f: camel + babies + dust, and where they just were
  my ($s, $f, $ms) = @_;
  my (undef, undef, undef, undef, $left, undef, $hi) = walk_parts($s, $f, $ms);
  my $A = $left - 7; $A = 0 if $A < 0;
  my $B = $hi + 1; $B = $track if $B > $track; $B = $A if $B < $A;
  return ($A, $B);
}

my (%DEL, %PREV);                # cached frame bodies; rows of the last composed frame
sub walk_frame {                 # walk_frame(s, sv, f) -> body to send after frame f-1 (cached)
  my ($s, $sv, $f) = @_;
  my $key = "$s|$sv|$esig"; my $d = $DEL{$key} //= [];
  return $d->[$f] if defined $d->[$f];
  my $body;
  if ($f == 0) {                                           # new lap: whole width, resets hoof prints
    $body = join '', @{ walk_rows($s, $sv, 0, 0, $track) };
  } else {
    my ($A, $B) = region($s, $f);
    my ($pA, $pB) = region($s, $f - 1);
    my $rows = walk_rows($s, $sv, $f, $A, $B);
    if ($A == $pA && $B == $pB) {                          # same strip as before: send changed rows only
      my $pk = "$key|" . ($f - 1);
      my $prev = $PREV{$pk} // walk_rows($s, $sv, $f - 1, $A, $B);
      $body = join '', map { $rows->[$_] ne $prev->[$_] ? $rows->[$_] : '' } 0 .. $CH;
    } else {
      $body = join '', @$rows;
    }
    %PREV = ("$key|$f" => $rows);
  }
  return $d->[$f] = "$SYN$body$SYF";
}

sub walk_full {                  # whole screen for frame f (entering walk, after a jump, sky change)
  my ($s, $sv, $f) = @_;
  return "$SYN" . join('', @{ walk_rows($s, $sv, $f, 0, $track) }) . $SYF;
}

sub twinkle {                    # redraw the stars that change, outside the camel strip
  my ($v, $A, $B) = @_; my $o = '';
  for my $t (@TWC) {
    my ($r, $c) = @$t; next if $c >= $A && $c < $B;
    $o .= "\e[" . ($r + 1) . ";" . ($c + 1) . "H\e[38;2;$SKY{$v}[$r][2*$c];48;2;$SKY{$v}[$r][2*$c+1]m\xe2\x96\x80";
  }
  out("$SYN$o$RST$SYF") if length $o;
}

# ---------------------------------------------------------------- the loop
my ($screen, $line, @st, $sfh) = ('', '');
my ($t_scan, $t_state, $lastf, $lastel, $label) = (0, 0, -1, -1, '');
my ($min, $night, $sv) = (0, 0, 'S');
my $ctime = $ENV{CAMEL_TIME} // '';
my %FC; my ($aline, $astep, $aper, $at0, $auntil, $wfps, $lastbody) = ('', 0, 0, 0, 0, 1, '');
my ($tzoff, $tz_at, $hk_n) = (0, -1e9, 0);
my $lastwk = '';                 # which walking picture is on screen (state|sky|helpers)

sub housekeeping {               # once a second, most of it far less often
  my ($now, $sec) = @_;
  my $hk = $hk_n++;
  my $c = $track + 1;
  if ($hk % 5 == 0 || $resized) {                          # every 5 s: newest session, window size
    my ($best, $bt) = (undef, -1);
    for my $f (glob("$dir/state-*")) { my $m = (stat $f)[9] // 0; ($best, $bt) = ($f, $m) if $m > $bt }
    if ($best) { ($sid) = $best =~ /state-(.*)$/ }
    $c = cols();
  }
  my @subs = glob("$dir/sub-$sid-*"); $nlive = scalar @subs;
  my %live;
  for my $f (@subs) { my $v = 0; if (open my $h, '<', $f) { $v = <$h> // 0; close $h } $live{$f} = ($v =~ /^(\d+)/ ? $1 : 0) }
  for my $e (@EFF) {
    if (exists $live{$e->{k}}) { $e->{g} = 0 }
    elsif (!$e->{g}) { $e->{g} = 1; $e->{until} = $sec * 1000 + int(($track + $CW) / $SPEED + 3) * 1000 }   # helper ended: its baby walks on and leaves
  }
  my %have = map { $_->{k} => 1 } @EFF;
  for my $f (keys %live) { push @EFF, { k => $f, sp => $live{$f}, g => 0 } unless $have{$f} }
  @EFF = grep { !$_->{g} || $_->{until} > $sec * 1000 } @EFF;                   # ghosts that never left the screen in time
  @EFF = sort { $a->{sp} <=> $b->{sp} or $a->{k} cmp $b->{k} } @EFF;
  @SUBT = map { $_->{sp} } @EFF;
  my $n = scalar @EFF; my $sig = join '', map { $_->{g} ? 'g' : 'b' } @EFF;
  if ($sec - $tz_at >= 3600) {                             # time zone offset: once an hour
    my @l = localtime $sec; my @g = gmtime $sec;
    $tzoff = (($l[2] - $g[2]) * 60 + ($l[1] - $g[1])) * 60;
    $tzoff += 86400 if $l[3] != $g[3] && ($l[5] * 400 + $l[7]) > ($g[5] * 400 + $g[7]);
    $tzoff -= 86400 if $l[3] != $g[3] && ($l[5] * 400 + $l[7]) < ($g[5] * 400 + $g[7]);
    $tz_at = $sec;
  }
  if ($ctime =~ /^(\d+):(\d+)$/) { $min = $1 * 60 + $2 } else { $min = int((($sec + $tzoff) % 86400) / 60) }
  $night = ($min < 330 || $min >= 1140);
  my $tr = $c - 1; $tr = 20 if $tr < 20;
  my $sk = int($min / 10);
  if ($sig ne $esig || $tr != $track || $sk ne $skykey || $resized) {
    out("\e[2J") if $tr != $track || $resized;
    ($nsub, $track, $skykey, $esig) = ($n, $tr, $sk, $sig);
    %DEL = (); %PREV = (); %FC = (); $aline = ''; $screen = ''; $resized = 0;
  }
}
sub ghost_check {                # drop an ended helper's baby once it has walked off the right edge; the baby behind closes the gap
  my ($s, $f, $ms) = @_;
  return 0 unless grep { $_->{g} } @EFF;
  return 0 if $glide_t && $ms - $glide_t < 900;           # one gap closes at a time (a baby already off the edge can wait)
  my $bxs = (walk_parts($s, $f, $ms))[7];
  for my $i (0 .. $#EFF) {
    next unless $EFF[$i]{g};
    my $gone = $i >= 3 || ($i < @$bxs && $bxs->[$i] >= $track);
    next unless $gone;
    splice @EFF, $i, 1;
    ($glide_t, $glide_k) = $i < 3 && $i < @EFF ? ($ms, $i + 1) : (0, 0);
    @SUBT = map { $_->{sp} } @EFF; $nsub = scalar @EFF; $esig = join '', map { $_->{g} ? 'g' : 'b' } @EFF;
    %DEL = (); %PREV = (); $screen = '';
    return 1;
  }
  return 0;
}
sub readstate {
  close $sfh if $sfh; $sfh = undef;
  if (open $sfh, '<', "$dir/state-$sid") { sysread($sfh, $line, 512); $line //= '' } else { $line = '' }
  @st = split ' ', $line;
}
sub walk_label {
  my ($s, $el) = @_;
  my $l = $s eq 'tool' ? "$BOLD${GRN}busy with a tool...$RST"
                       : sprintf("%s %d:%02d", "$BOLD${GRN}trekking...$RST", int($el / 60), $el % 60);
  $l .= $nlive == 1 ? " $DIM+1 helper$RST" : $nlive > 1 ? " $DIM+$nlive helpers$RST" : '';
  return $l;
}

while (1) {
  my $now = time; my $ms = int($now * 1000); my $sec = int($now);
  if ($sec != $t_scan || $resized) { $t_scan = $sec; housekeeping($now, $sec) }
  if ($screen ne 'W' || $ms - $t_state >= 500) { $t_state = $ms; readstate() }
  my ($s, $since, $walked, $ev, $evt, $wake) = @st;
  $s ||= 'idle'; $since ||= $sec; $walked ||= 0; $ev ||= '-'; $evt ||= 0; $wake ||= 0;
  my $deep = ($s eq 'idle' && $ms - $since * 1000 > 600000);
  $sv = ($night && int($sec / ($deep ? 30 : 2)) % 2) ? 'T' : 'S';
  my $walk = ($s eq 'working' || $s eq 'tool');
  my $real = $ms - ($since + $walked) * 1000;

  if ($walk && !($wake && $real < $WAKE) && !($ev eq 'stumble' && $ms - $evt * 1000 < 900)) {
    # ------------------------------------------------------------ walking, 30 fps
    load_sky();
    my $N = ($track + $CW) * $SUB;
    my $base = $walked * 1000 + $real - ($wake ? $WAKE : 0) - $ms;          # wms = ms + base
    my $fa = int(($ms + $base) * $FPS / 1000);                                # absolute frame number
    my $f = $fa % $N;
    next if ghost_check($s, $f, $ms);                                         # an ended helper's baby has left the screen
    my (undef, undef, undef, undef, undef, $entering) = walk_parts($s, $f, $ms);
    if ($entering) {                                                          # a baby is walking in: draw live
      my ($A, $B) = region($s, $f, $ms);
      out($screen eq 'W' ? "$SYN" . join('', @{ walk_rows($s, $sv, $f, $A, $B, $ms) }) . $SYF
                         : "$SYN" . join('', @{ walk_rows($s, $sv, $f, 0, $track, $ms) }) . $SYF);
      $screen = 'W'; $skyv = $sv; $lastf = -1;                               # full redraw once it has arrived
      my $el = int($real / 1000); $el = 0 if $el < 0;
      if ($el != $lastel) { $lastel = $el; my $l = walk_label($s, $el); if ($l ne $label) { out("\e[" . ($CH + 2) . ";1H$l\e[K"); $label = $l } }
      my $tn = ($fa + 1) * 1000 / $FPS - $base + 0.5;
      select(undef, undef, undef, ($tn - time * 1000) / 1000);
      next;
    }
    my $wk = "$s|$sv|$esig";
    if ($screen ne 'W' || $sv ne $skyv || $lastf < 0 || $wk ne $lastwk) {   # new state: never diff against another state's frame
      out(walk_full($s, $sv, $f)); $lastel = -1; $label = '';
    } elsif ($f != $lastf) {
      if ($f == ($lastf + 1) % $N) { out(walk_frame($s, $sv, $f)) }
      else { out(walk_full($s, $sv, $f)); $lastel = -1; $label = '' }         # skipped frames: redraw all
    }
    $screen = 'W'; $skyv = $sv; $lastf = $f; $lastwk = $wk;
    my $el = int($real / 1000); $el = 0 if $el < 0;
    if ($el != $lastel) { $lastel = $el; my $l = walk_label($s, $el); if ($l ne $label) { out("\e[" . ($CH + 2) . ";1H$l\e[K"); $label = $l } }

    # fast path: replay cached frames until the next 5-second mark, very little code per frame
    my $end = ($sec - $sec % 5 + 5) * 1000;
    my $d = $DEL{"$s|$sv|$esig"};
    my $k = 15;
    while (1) {
      my $tn = ($fa + 1) * 1000 / $FPS - $base + 0.5;                       # next frame time (ms)
      select(undef, undef, undef, ($tn - time * 1000) / 1000);
      $fa++; $f = $fa % $N;
      my $b = $f ? $d->[$f] : undef;                                         # lap start / not cached: slow path
      last unless defined $b;
      syswrite STDOUT, $b; $lastf = $f;
      next if --$k;
      # twice a second: clock, label, state, twinkle
      $k = 15;
      $ms = int(time * 1000);
      last if $ms >= $end || $resized;
      last if int(($ms + $base) * $FPS / 1000) - $fa > 1;                    # fell behind: resync
      my $l = ''; if ($sfh) { sysseek($sfh, 0, 0); sysread($sfh, $l, 512) }
      last if $l ne $line;
      my @sb = glob("$dir/sub-$sid-*"); if (@sb != $nlive) { $t_scan = 0; last }
      if (ghost_check($s, $f, $ms)) { $t_scan = 0; last }      # a helper started/stopped
      my $e2 = int(($ms - ($since + $walked) * 1000) / 1000);
      if ($e2 != $lastel && $s eq 'working') { $lastel = $e2; out("\e[" . ($CH + 2) . ";1H" . walk_label($s, $e2) . "\e[K") }
      if ($night) {
        my $nv = int($ms / 2000) % 2 ? 'T' : 'S';
        if ($nv ne $skyv) {                                                   # twinkle: new variant strip + stars
          my ($A, $B) = region($s, $f);
          out(walk_full_strip($s, $nv, $f, $A, $B)); twinkle($nv, $A, $B);
          $skyv = $sv = $nv; $d = $DEL{"$s|$sv|$esig"} //= [];
        }
      }
    }
    next;
  }

  # ---------------------------------------------- standing, lying, sleeping...
  # these repeat on a cycle the renderer reports: each step is rendered once
  $skyv = $sv; $lastf = -1;
  if ($line ne $aline) { %FC = (); $aline = $line; $astep = 0 }
  my $ph = ($astep > 0 && $ms < $auntil) ? int(($ms - $at0) / $astep) % int($aper / $astep) : undef;
  my $body = defined $ph ? $FC{"$sv|$ph"} : undef;
  unless (defined $body) {
    my ($len, $fps, $xm, $st_, $pe, $t0, $un, $b) = ask("F $ms $track $nlive $sv $sid 1");
    my @cy = ($st_ || 0, $pe || 0, $t0 || 0, $un || 0);
    %FC = () if "@cy" ne "$astep $aper $at0 $auntil";
    $wfps = $fps || 1; ($astep, $aper, $at0, $auntil) = @cy;
    $b =~ s/^\e\[H//;                                      # absolute rows: never scrolls
    my $i = 0; $b = join '', map { "\e[" . (++$i) . ";1H$_" } split /\n/, $b, -1;
    $body = "$SYN$b$SYF";
    if ($astep > 0 && $ms < $auntil) {
      $ph = int(($ms - $at0) / $astep) % int($aper / $astep);
      %FC = () if keys %FC > 80;
      $FC{"$sv|$ph"} = $body;
    }
  }
  if ($screen ne 'F' || $body ne $lastbody) { out($body); $lastbody = $body }
  $screen = 'F'; $lastel = -1; $label = '';
  my $delay;
  if ($astep > 0 && $ms < $auntil) {                      # sleep until the picture changes (state checked 2x/s)
    my $n = int($aper / $astep); my $to = $astep - ($ms - $at0) % $astep + 1;
    for (my $j = 1; $j < $n && $to < 500; $j++) {
      my $nb = $FC{"$sv|" . (($ph + $j) % $n)};
      last unless defined $nb && $nb eq $body;
      $to += $astep;
    }
    $to = 500 if $to > 500;
    $delay = $to / 1000;
  } else { $delay = 1 / $wfps }
  select(undef, undef, undef, $delay);
}

sub walk_full_strip {            # the camel strip of frame f in sky variant v (used when stars twinkle)
  my ($s, $v, $f, $A, $B) = @_;
  return "$SYN" . join('', @{ walk_rows($s, $v, $f, $A, $B) }) . $SYF;
}

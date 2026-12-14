#!/usr/bin/env bash
# Installs the HD camel into ~/.claude/camel and wires up ~/.claude/settings.json.
# Run from the unzipped folder:   bash install.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
dest="$HOME/.claude/camel"
settings="$HOME/.claude/settings.json"

mkdir -p "$dest/sprites"
cp "$here"/statusline.sh "$here"/camel-hook.sh "$here"/camel-watch.sh "$here"/camel-watch-bash.sh \
   "$here"/camel-lib.sh "$here"/camel-render.sh "$here"/camel-player.pl "$here"/camel-demo.sh "$dest/"
cp "$here"/sprites/*.sh "$dest/sprites/"
echo "Copied files to $dest"

if [ ! -f "$settings" ]; then
  cp "$here/settings-snippet.json" "$settings"
  echo "Created $settings"
else
  cp "$settings" "$settings.bak-camel"
  echo "Backed up settings.json to settings.json.bak-camel"
  topath() { command -v cygpath >/dev/null && cygpath -w "$1" || echo "$1"; }
  S=$(topath "$settings"); N=$(topath "$here/settings-snippet.json")
  # replace any earlier camel hooks, keep everything else
  merge_js='const fs=require("fs");const [p,q]=process.argv.slice(1);const a=JSON.parse(fs.readFileSync(p,"utf8"));const b=JSON.parse(fs.readFileSync(q,"utf8"));a.statusLine=b.statusLine;a.hooks=a.hooks||{};const isCamel=e=>(e.hooks||[]).some(h=>String(h.command||"").includes("camel-hook.sh"));for(const k of Object.keys(a.hooks)){a.hooks[k]=a.hooks[k].filter(e=>!isCamel(e));if(!a.hooks[k].length)delete a.hooks[k]}for(const k in b.hooks){a.hooks[k]=(a.hooks[k]||[]).concat(b.hooks[k])}fs.writeFileSync(p,JSON.stringify(a,null,2))'
  merge_py='import json,sys;p,q=sys.argv[1:3];a=json.load(open(p,encoding="utf-8"));b=json.load(open(q,encoding="utf-8"));a["statusLine"]=b["statusLine"];h=a.setdefault("hooks",{})
cam=lambda e:any("camel-hook.sh" in str(x.get("command","")) for x in e.get("hooks",[]))
for k in list(h):
    h[k]=[e for e in h[k] if not cam(e)]
    if not h[k]: del h[k]
for k,v in b["hooks"].items(): h.setdefault(k,[]).extend(v)
json.dump(a,open(p,"w",encoding="utf-8"),indent=2)'
  if command -v node >/dev/null && node -e "$merge_js" "$S" "$N" 2>/dev/null; then
    echo "Updated settings.json (node)"
  elif command -v python3 >/dev/null && python3 -c "$merge_py" "$S" "$N" 2>/dev/null; then
    echo "Updated settings.json (python)"
  elif command -v python >/dev/null && python -c "$merge_py" "$S" "$N" 2>/dev/null; then
    echo "Updated settings.json (python)"
  else
    echo "Could not update automatically. Replace the camel entries in $settings"
    echo "with the contents of settings-snippet.json by hand."
  fi
fi
rm -f "$dest"/sky-cache-* "$dest"/plan-* "$dest"/sl-* 2>/dev/null || true   # caches from older versions
rm -f "$dest"/sprites/ground.sh 2>/dev/null || true

echo
echo "Done. Restart claude."
echo "Smooth version: open another terminal tab or pane and run   bash ~/.claude/camel/camel-watch.sh"
echo "Tour of every state:                                        bash ~/.claude/camel/camel-demo.sh"
command -v perl >/dev/null 2>&1 || echo "(perl not found: the smooth version will use the heavier pure-bash animator)"

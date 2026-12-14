#!/usr/bin/env bash
# Removes the camel: its hooks and status line from ~/.claude/settings.json, and ~/.claude/camel.
# Run:   bash uninstall.sh      (then restart Claude Code)
dest="$HOME/.claude/camel"
settings="$HOME/.claude/settings.json"
pkill -f '^perl .*camel-player\.pl' 2>/dev/null; pkill -f '^bash .*camel-render\.sh' 2>/dev/null
if [ -f "$settings" ]; then
  cp "$settings" "$settings.bak-camel-uninstall"
  topath() { command -v cygpath >/dev/null && cygpath -w "$1" || echo "$1"; }
  S=$(topath "$settings")
  clean_js='const fs=require("fs");const p=process.argv[1];const a=JSON.parse(fs.readFileSync(p,"utf8"));const isCamel=e=>(e.hooks||[]).some(h=>String(h.command||"").includes("camel-hook.sh"));if(a.statusLine&&String(a.statusLine.command||"").includes("camel"))delete a.statusLine;for(const k of Object.keys(a.hooks||{})){a.hooks[k]=a.hooks[k].filter(e=>!isCamel(e));if(!a.hooks[k].length)delete a.hooks[k]}if(a.hooks&&!Object.keys(a.hooks).length)delete a.hooks;fs.writeFileSync(p,JSON.stringify(a,null,2))'
  clean_py='import json,sys;p=sys.argv[1];a=json.load(open(p,encoding="utf-8"))
if "camel" in str(a.get("statusLine",{}).get("command","")): del a["statusLine"]
h=a.get("hooks",{})
for k in list(h):
    h[k]=[e for e in h[k] if not any("camel-hook.sh" in str(x.get("command","")) for x in e.get("hooks",[]))]
    if not h[k]: del h[k]
if "hooks" in a and not h: del a["hooks"]
json.dump(a,open(p,"w",encoding="utf-8"),indent=2)'
  if command -v node >/dev/null && node -e "$clean_js" "$S" 2>/dev/null; then echo "Removed camel from settings.json (node)"
  elif command -v python3 >/dev/null && python3 -c "$clean_py" "$S" 2>/dev/null; then echo "Removed camel from settings.json (python)"
  elif command -v python >/dev/null && python -c "$clean_py" "$S" 2>/dev/null; then echo "Removed camel from settings.json (python)"
  else echo "Could not edit settings.json automatically: delete the statusLine entry and every hook whose command contains camel-hook.sh."; fi
fi
rm -rf "$dest"
echo "Removed $dest. Your old settings are saved as settings.json.bak-camel-uninstall. Restart Claude Code."

#!/usr/bin/env bash
# この設定（WezTerm + tmux + Claude Code）を、WSL の中から入れる。
# 何度実行してもよい。置き換える前のファイルは <元の名前>.bak-<日時> に残す。
#
#   ./install.sh
#
# 入れるもの:
#   ~/.tmux.conf                      → tmux/tmux.conf へのリンク
#   ~/.local/bin/wezterm-tmux         → bin/wezterm-tmux へのリンク
#   ~/.local/bin/claude-session       → bin/claude-session へのリンク
#   ~/.claude/CLAUDE.md               → claude/CLAUDE.md へのリンク
#   ~/.claude/hooks/*, ~/.claude/skills/*/*
#                                     → claude/hooks, claude/skills の各ファイルへのリンク
#   ~/.claude/settings.json           ← claude/settings.json を反映する
#                                       （hooks 以外の項目は上書き、hooks は無いものだけ足す。
#                                        ここに無い項目は、その端末の値のまま残す）
#   %USERPROFILE%\.wezterm.lua        ← このリポジトリの wezterm/wezterm.lua を読み込む小さなファイルを作る
#
# 環境変数:
#   WIN_HOME=/mnt/c/Users/<name>  Windows 側のユーザーフォルダー（省略すると自動で調べる）
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"

say() { printf '%s\n' "$*"; }
warn() { printf '注意: %s\n' "$*" >&2; }
die() { printf 'エラー: %s\n' "$*" >&2; exit 1; }

command -v wslpath >/dev/null || die "WSL の中で実行してください"
# ディストリ名は \\wsl.localhost\<名前>\ から取る（tmux の中では WSL_DISTRO_NAME が無いことがある）
DISTRO="$(wslpath -w / | sed -E 's|^\\\\[^\\]+\\([^\\]+).*|\1|')"
[ -n "$DISTRO" ] || die "WSL のディストリ名を調べられません"

# 置き換える前のファイルを残す。中身が同じなら残さずに消す
backup() {
  local dst="$1" src="$2"
  if [ -n "$src" ] && [ -f "$dst" ] && [ ! -L "$dst" ] && cmp -s "$src" "$dst"; then
    rm -f "$dst"
  elif [ -e "$dst" ] || [ -L "$dst" ]; then
    mv "$dst" "$dst.bak-$STAMP"
    say "  控え: $dst.bak-$STAMP"
  fi
}

link() {
  local src="$REPO/$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    say "そのまま: $dst"
    return
  fi
  backup "$dst" "$src"
  ln -s "$src" "$dst"
  say "リンク: $dst → $src"
}

say "== WSL 側"
link tmux/tmux.conf "$HOME/.tmux.conf"
link bin/wezterm-tmux "$HOME/.local/bin/wezterm-tmux"
link bin/claude-session "$HOME/.local/bin/claude-session"
link claude/CLAUDE.md "$HOME/.claude/CLAUDE.md"
# skill はディレクトリごとではなく、ファイルごとにリンクする（Claude Code が確実に読めるように）
while IFS= read -r -d '' f; do
  rel="${f#"$REPO/"}"
  link "$rel" "$HOME/.claude/${rel#claude/}"
done < <(find "$REPO/claude/hooks" "$REPO/claude/skills" -type f ! -path '*/__pycache__/*' -print0 | sort -z)

command -v tmux >/dev/null || warn "tmux がありません（sudo apt install tmux）"
command -v python3 >/dev/null || die "python3 がありません（sudo apt install python3）"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) warn "~/.local/bin が PATH にありません。claude-session を使うなら PATH に足してください" ;;
esac

say "== Claude Code の設定（settings.json）"
python3 - "$REPO/claude/settings.json" "$HOME/.claude/settings.json" "$STAMP" <<'EOF'
import json, shutil, sys
from pathlib import Path

repo_path, settings_path, stamp = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
repo = json.loads(repo_path.read_text())
settings = json.loads(settings_path.read_text()) if settings_path.exists() else {}

# hooks 以外は、リポジトリの値で上書きする
changed = [key for key, value in repo.items() if key != "hooks" and settings.get(key) != value]
for key in changed:
    settings[key] = repo[key]

# hooks は、まだ登録されていないコマンドだけ足す（その端末で足した hooks は消さない）
snippet = repo.get("hooks", {})
hooks = settings.setdefault("hooks", {})
added = 0
for event, groups in snippet.items():
    current = hooks.setdefault(event, [])
    known = {h.get("command") for g in current for h in g.get("hooks", [])}
    for group in groups:
        missing = [h for h in group["hooks"] if h["command"] not in known]
        if missing:
            current.append({**group, "hooks": missing})
            known.update(h["command"] for h in missing)
            added += len(missing)

if changed:
    print(f"上書き: {', '.join(changed)}")
if added:
    print(f"hooks を追加: {added} 件")
if not changed and not added:
    print("そのまま: すべて反映済み")
else:
    if settings_path.exists():
        shutil.copy2(settings_path, f"{settings_path}.bak-{stamp}")
        print(f"  控え: {settings_path}.bak-{stamp}")
    settings_path.parent.mkdir(parents=True, exist_ok=True)
    settings_path.write_text(json.dumps(settings, ensure_ascii=False, indent=2) + "\n")
    print(f"書き込み: {settings_path}（起動中の Claude Code には、次に起動したときから効く）")
EOF

say "== Windows 側"
if [ -z "${WIN_HOME:-}" ]; then
  win_profile="$(cd /mnt/c && powershell.exe -NoProfile -NonInteractive -Command \
    '[Environment]::GetFolderPath("UserProfile")' | tr -d '\r')" ||
    die "Windows のユーザーフォルダーを調べられません。WIN_HOME=/mnt/c/Users/<name> を付けて実行してください"
  WIN_HOME="$(wslpath "$win_profile")"
fi
[ -d "$WIN_HOME" ] || die "Windows のユーザーフォルダーがありません: $WIN_HOME"

stub="$WIN_HOME/.wezterm.lua"
marker='-- my_favorite_settings: install.sh が作った読み込み用ファイル'
main_win="$(wslpath -w "$REPO/wezterm/wezterm.lua")"
tmp="$(mktemp)"; chmod 644 "$tmp"
cat >"$tmp" <<EOF
$marker。手で編集しない。
-- 設定の本体は WSL 側のリポジトリ（$REPO/wezterm/wezterm.lua）にある。
-- 本体を保存すると、WezTerm が自動で読み直す。
local wezterm = require 'wezterm'

local path = [[$main_win]]
local opts = { wsl_distro = '$DISTRO', linux_home = '$HOME' }

-- 読み込んだファイルは自動の読み直しの対象にならないので、明示的に加える
wezterm.add_to_config_reload_watch_list(path)

local chunk, err = loadfile(path)
if chunk then
  local ok, result = pcall(chunk, opts)
  if ok then
    return result
  end
  err = result
end

-- WSL 側が読めない場合は、既定の設定で起動する
wezterm.log_error('my_favorite_settings の wezterm.lua を読み込めませんでした: ' .. tostring(err))
return {}
EOF
if [ -f "$stub" ] && cmp -s "$tmp" "$stub"; then
  say "そのまま: $stub"
  rm -f "$tmp"
else
  if [ -e "$stub" ] && ! grep -qF -- "$marker" "$stub"; then
    backup "$stub" ""
  fi
  mv "$tmp" "$stub"
  say "作成: $stub"
fi
if [ -e "$WIN_HOME/.config/wezterm/wezterm.lua" ]; then
  warn "$WIN_HOME/.config/wezterm/wezterm.lua もあります。WezTerm がそちらを読むことがあるので、不要なら消してください"
fi

say "完了。WezTerm を起動し直す（または設定を読み直す）と反映されます。"

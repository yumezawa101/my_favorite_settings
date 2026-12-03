#!/usr/bin/env python3
"""Claude Code hook: raise a Windows toast when Claude is waiting for input or has finished.

Usage (settings.json hooks): claude-notify.py <waiting|done|working|resume|clear>
  waiting  許可・質問待ち → 通知
  done     応答完了       → 通知
  working  作業中         → 通知を消す
  resume   waiting のときだけ working に戻す（許可・回答の直後用。全ツールで呼ばれるので軽く抜ける）
  clear    状態を消す（セッション終了時）

状態は Claude のセッションごとに $XDG_RUNTIME_DIR/claude-notify/ に保存する。

通知は WSL から powershell.exe で Windows のトーストを出す。Claude ごとに Tag を固定しているので、
同じ Claude の通知は 1 枚に上書きされ、次のお願いを送ると通知センターから消える。
"""
import base64
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HEADINGS = {"waiting": "🔔 確認待ち", "done": "✅ 完了"}
DEFAULT_DETAIL = {"waiting": "入力を待っています", "done": "応答が終わりました"}

STATE_DIR = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp") / "claude-notify"

# Windows のトースト。Claude ごとに Tag を固定し、同じ Tag の通知は上書き・削除できるようにする
TOAST_PS_HEADER = r"""
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
$ProgressPreference = 'SilentlyContinue'
$appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
$group = 'claude-code'
function Decode($s) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s)) }
$tag = Decode '__TAG__'
"""
TOAST_REMOVE_PS = r"""
[Windows.UI.Notifications.ToastNotificationManager]::History.Remove($tag, $group, $appId)
"""
TOAST_SHOW_PS = r"""
$title = [Security.SecurityElement]::Escape((Decode '__TITLE__'))
$body = [Security.SecurityElement]::Escape((Decode '__BODY__'))
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$title</text><text>$body</text></binding></visual></toast>")
$toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
$toast.Tag = $tag
$toast.Group = $group
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
"""


def read_state(path):
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def run_powershell(script, **values):
    """PowerShell をバックグラウンドで投げっぱなしにする（フックが Claude Code を待たせないように）"""
    if not shutil.which("powershell.exe"):
        return
    script = TOAST_PS_HEADER + script
    for key, value in values.items():
        # 日本語や記号を安全に渡すため、値は UTF-8 の Base64 で埋め込んで PowerShell 側で戻す
        script = script.replace(f"__{key}__", base64.b64encode(value.encode()).decode())
    subprocess.Popen(
        ["powershell.exe", "-NoProfile", "-NonInteractive", "-EncodedCommand",
         base64.b64encode(script.encode("utf-16-le")).decode()],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def main():
    state = sys.argv[1] if len(sys.argv) > 1 else "clear"
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        payload = {}

    path = STATE_DIR / f"session-{payload.get('session_id', 'unknown')}"
    previous = read_state(path)
    if state == "resume":
        if previous != "waiting":
            return
        state = "working"
    if state == previous:
        # 同じ状態が続けて来ても（許可プロンプトと AskUserQuestion の重複など）何もしない
        return

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    if state == "clear":
        path.unlink(missing_ok=True)  # .toast は下で通知を消すときに消す
    else:
        path.write_text(state)

    toast_flag = path.with_name(path.name + ".toast")
    if state not in HEADINGS:
        # 次のお願いを送った・許可した・終了した → この Claude の通知はもう不要なので消す
        if toast_flag.exists():
            toast_flag.unlink(missing_ok=True)
            run_powershell(TOAST_REMOVE_PS, TAG=path.name)
        return
    where = os.path.basename(payload.get("cwd") or os.getcwd())
    detail = payload.get("message") or DEFAULT_DETAIL[state]
    toast_flag.touch()
    run_powershell(TOAST_SHOW_PS, TAG=path.name, TITLE=f"{HEADINGS[state]} ｜ {where}", BODY=detail)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # フックの失敗で Claude Code を止めない
        print(f"claude-notify: {exc}", file=sys.stderr)
    sys.exit(0)

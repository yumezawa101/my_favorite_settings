# my_favorite_settings

Windows の WezTerm から WSL の Ubuntu を使うための設定です。

- **WezTerm**（Windows 側）：タブ・画面分割・キー操作・見た目を受け持つ
- **tmux**（WSL 側）：WezTerm を閉じても作業を残すためだけに使う。ステータスバーとプレフィックスキーは無効にしてある
- **Claude Code**：全プロジェクト共通の指示（`CLAUDE.md`）、skill、hooks、設定（`settings.json`）。入力待ち・応答完了は Windows のトーストで知らせる

## 中身

| ファイル | 入る場所 | 役割 |
|---|---|---|
| `wezterm/wezterm.lua` | （Windows 側の読み込み用ファイルから読む） | WezTerm の設定の本体 |
| `tmux/tmux.conf` | `~/.tmux.conf` | tmux の見た目と操作を消し、端末の機能を WezTerm に通す |
| `bin/wezterm-tmux` | `~/.local/bin/wezterm-tmux` | WezTerm の各ペインを tmux のセッションで包む |
| `bin/claude-session` | `~/.local/bin/claude-session` | Claude Code のセッションを tmux で並行して立てる |
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` | Claude Code への全プロジェクト共通の指示 |
| `claude/settings.json` | `~/.claude/settings.json` に反映 | Claude Code の設定と hooks |
| `claude/hooks/claude-notify.py` | `~/.claude/hooks/` | 入力待ち・完了を Windows のトーストで知らせる |
| `claude/hooks/ja-reply.py` | `~/.claude/hooks/` | 返答を日本語にする（毎回の念押しと、英語中心の返答の書き直し） |
| `claude/skills/web-browse-search/` | `~/.claude/skills/` | ログイン済みの Chrome を使って Web で調べる（Windows 版 `claude.exe` を `--chrome` で動かす） |
| `claude/skills/youtube-review/` | `~/.claude/skills/` | YouTube の動画を Gemini API で解析してまとめる |
| `install.sh` | — | 上のすべてを入れる |

## 必要なもの

- Windows 10 / 11 と WSL2（Ubuntu など）
- [WezTerm](https://wezterm.org/)（Windows 版）
- WSL 側の `tmux` と `python3`（`sudo apt install tmux python3`）
- フォント [PlemolJP](https://github.com/yuru7/PlemolJP) の Console NF（無ければ Consolas で表示する）
- 通知を使う場合は [Claude Code](https://code.claude.com/)

## 入れ方

WSL の中で実行します。

```bash
git clone https://github.com/yumezawa101/my_favorite_settings.git ~/my_favorite_settings
~/my_favorite_settings/install.sh
```

`install.sh` がすること：

- WSL 側のファイル（`CLAUDE.md`・hooks・skill はファイルごと）を、このリポジトリへのシンボリックリンクにする
- `~/.claude/settings.json` に `claude/settings.json` を反映する。hooks 以外の項目はリポジトリの値で上書きし、hooks はまだ無いものだけ足す。リポジトリに無い項目（その端末のアカウントに固有の値など）はそのまま残す
- Windows の `%USERPROFILE%\.wezterm.lua` に、このリポジトリの `wezterm/wezterm.lua` を読み込む小さなファイルを作る。WSL のディストリ名とホームディレクトリは、ここに書き込んで本体に渡す

置き換える前のファイルは `<元の名前>.bak-<日時>` に残します。何度実行しても大丈夫です。

## 更新のしかた

```bash
cd ~/my_favorite_settings && git pull
```

- **WezTerm**：本体の保存を検知して自動で読み直す
- **tmux**：`tmux source-file ~/.tmux.conf` で読み直す
- **Claude Code**：`CLAUDE.md`・hooks・skill はリンクなので、そのまま反映される。`settings.json` は `install.sh` をもう一度実行して反映する。どれも次に起動したセッションから効く

## 主な動き

- **タブ**：Ctrl+T で新しいタブ（WSL の `/opt` で開く）、Ctrl+W で閉じる（確認なし）、Ctrl+Shift+T で閉じたタブを戻す
- **貼り付け**：Ctrl+V と右クリック。Claude Code が動いているペインには Ctrl+V をそのまま渡す（画像の貼り付けのため）
- **起動し直したとき**：前回のタブ構成を `%USERPROFILE%\.wezterm-tmux-tabs.tsv` に記録しておき、生きている tmux のセッションにつなぎ直す。WSL が止まらないように、常駐プロセス（`sleep infinity`）を 1 つ立てる
- **タブ名**：Claude Code の付けるタイトルを、先頭の記号を外して表示する
- **通知**：許可・質問待ちで「🔔 確認待ち」、応答完了で「✅ 完了」のトーストを出す。次の依頼を送るか許可すると消える

## 注意

- WezTerm は起動時に `\\wsl.localhost\` 経由で本体を読むので、WSL も一緒に起動します。読めなかったときは WezTerm の既定の設定で起動します
- 起動メニュー（Alt+Shift+L）には Kali Linux（WSL）も並んでいます。Kali Linux が入っていない端末では、選んでも開きません
- `youtube-review` skill は、別に用意した解析スクリプト（`/opt/20261130_gadget/tools/yt_gemini.py`）と Gemini API のキー（`~/.config/yt-gemini/api_key`）を使います。どちらもこのリポジトリには入っていないので、skill だけ入れても動きません
- `web-browse-search` skill は、Windows 側に Claude Code（`claude.exe`）と Chrome の Claude 拡張が入っている必要があります
- Claude Code の認証情報、会話の履歴、メモリ、アカウントに固有の設定（`remote` など）は入れていません

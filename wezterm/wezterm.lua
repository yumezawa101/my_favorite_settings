-- WezTerm の設定の本体。Windows 側の %USERPROFILE%\.wezterm.lua（install.sh が作る読み込み用ファイル）から
-- 端末ごとの値（WSL のディストリ名と Linux 側のホーム）を受け取って読み込まれる。
local opts = ... or {}

local wezterm = require 'wezterm'
local mux = wezterm.mux
local config = wezterm.config_builder()

-- WSL のディストリと、各ペインを tmux で包むスクリプト（~/.local/bin/wezterm-tmux）
local WSL_DISTRO = opts.wsl_distro or 'Ubuntu'
local WSL_DOMAIN = 'WSL:' .. WSL_DISTRO
local TMUX_WRAPPER = (opts.linux_home or '/root') .. '/.local/bin/wezterm-tmux'
-- どのタブがどの tmux セッションを表示しているかの記録（起動し直したときの復元に使う）
local SNAPSHOT_FILE = wezterm.home_dir .. '/.wezterm-tmux-tabs.tsv'
local save_snapshot -- 下の「起動し直しても元のセッションで続ける」で定義する

-- Tokyo Night パレット（タブバー/ステータスで使い回す）
local palette = {
  bg = '#1a1b26',
  bg_dark = '#16161e',
  bg_highlight = '#292e42',
  fg = '#c0caf5',
  fg_dim = '#565f89',
  blue = '#7aa2f7',
  magenta = '#bb9af7',
  green = '#9ece6a',
}

------------------------------------------------------------
-- 見た目
------------------------------------------------------------
config.color_scheme = 'Tokyo Night'

config.font = wezterm.font_with_fallback {
  'PlemolJP Console NF',
  'Consolas',
}
config.font_size = 12.0
config.line_height = 1.1

config.initial_cols = 120
config.initial_rows = 32
config.window_padding = { left = 10, right = 10, top = 6, bottom = 6 }
config.window_background_opacity = 1.0
config.window_decorations = 'INTEGRATED_BUTTONS|RESIZE'

config.default_cursor_style = 'BlinkingBar'
config.cursor_blink_rate = 600
config.inactive_pane_hsb = { saturation = 0.85, brightness = 0.7 }

config.scrollback_lines = 10000
config.audible_bell = 'Disabled'

------------------------------------------------------------
-- シェル / 起動メニュー
------------------------------------------------------------
-- WSL の既定ディストリが何であっても、WSL_DISTRO で開く
config.default_domain = WSL_DOMAIN

-- Ubuntu のタブは /opt で開き、tmux のセッションで包む（WezTerm を閉じても作業が残る）
local wsl_domains = wezterm.default_wsl_domains()
for _, domain in ipairs(wsl_domains) do
  if domain.name == WSL_DOMAIN then
    domain.default_cwd = '/opt'
    domain.default_prog = { TMUX_WRAPPER }
  end
end
config.wsl_domains = wsl_domains

config.launch_menu = {
  { label = WSL_DISTRO .. ' (WSL)', domain = { DomainName = WSL_DOMAIN } },
  { label = 'Kali Linux (WSL)', domain = { DomainName = 'WSL:kali-linux' } },
  {
    label = 'Windows PowerShell',
    domain = { DomainName = 'local' },
    args = { 'powershell.exe', '-NoLogo' },
  },
  {
    label = 'コマンドプロンプト',
    domain = { DomainName = 'local' },
    args = { 'cmd.exe' },
  },
}

-- 閉じるときに確認（y を押す）を出さない。
-- ×ボタンなどでウィンドウを閉じるときは window_close_confirmation、
-- タブを閉じるキーはこの設定の対象外なので、下の close_tab で確認なしに閉じる。
-- 閉じたタブの tmux セッションは、次に WezTerm を起動したときに片付けられる（それまでは Ctrl+Shift+T で戻せる）
config.window_close_confirmation = 'NeverPrompt'

------------------------------------------------------------
-- タブの開け閉め（ブラウザと同じ操作）
------------------------------------------------------------
--   Ctrl+T        新しいタブ（いつも Ubuntu の /opt で開く）
--   Ctrl+W        今のタブを閉じる（確認なし）。Ctrl+Shift+W も同じ
--   Ctrl+Shift+T  閉じたタブを復活する（新しく閉じたものから順に）
-- 仕組み: 閉じるときにタブ内の tmux セッション名（ユーザー変数 wez_tmux）を
-- wezterm.GLOBAL.closed_tabs に積んでおき、復活のときにそのセッションへつなぎ直す。
-- 1 行 = 1 タブ、タブ内のペインのセッション名をタブ文字で区切る。WezTerm を起動し直すと消える。
-- 戻せるのは tmux で包んだ Ubuntu のタブだけ（exit で終わったタブや Kali / PowerShell は戻せない）。
-- 代わりに Ctrl+W / Ctrl+T は中のプログラムに届かなくなる
-- （単語を消す: bash は Alt+Backspace、Claude Code は Ctrl+Backspace）。

local function close_tab(window, pane)
  local sessions = {}
  for _, p in ipairs(pane:tab():panes()) do
    local session = p:get_user_vars().wez_tmux
    if session and session ~= '' then
      table.insert(sessions, session)
    end
  end
  if #sessions > 0 then
    wezterm.GLOBAL.closed_tabs = (wezterm.GLOBAL.closed_tabs or '') .. table.concat(sessions, '\t') .. '\n'
  end
  window:perform_action(wezterm.action.CloseCurrentTab { confirm = false }, pane)
end

local function reopen_tab(window, _pane)
  local lines = {}
  for line in (wezterm.GLOBAL.closed_tabs or ''):gmatch '[^\n]+' do
    table.insert(lines, line)
  end

  local alive = {}
  if #lines > 0 then
    local ok, out = wezterm.run_child_process {
      'wsl.exe', '-d', WSL_DISTRO, '--exec', 'tmux', 'list-sessions', '-F', '#{session_name}',
    }
    if ok then
      for name in out:gmatch '[^\r\n]+' do
        alive[name] = true
      end
    end
  end

  -- 新しく閉じたものから順に、まだ生きているセッションがあるタブを探す
  while #lines > 0 do
    local sessions = {}
    for session in table.remove(lines):gmatch '[^\t]+' do
      if alive[session] then
        table.insert(sessions, session)
      end
    end
    if #sessions > 0 then
      wezterm.GLOBAL.closed_tabs = #lines > 0 and (table.concat(lines, '\n') .. '\n') or ''
      local function spawn(session)
        return { domain = { DomainName = WSL_DOMAIN }, args = { TMUX_WRAPPER, 'attach', session } }
      end
      local tab, last = window:mux_window():spawn_tab(spawn(sessions[1]))
      -- 複数のペインがあった場合は右に分割して並べる（分割の形までは戻らない）
      for i = 2, #sessions do
        local s = spawn(sessions[i])
        s.direction = 'Right'
        last = last:split(s)
      end
      tab:activate()
      return
    end
  end

  wezterm.GLOBAL.closed_tabs = ''
  window:toast_notification('WezTerm', '復活できる閉じたタブはありません', nil, 3000)
end

------------------------------------------------------------
-- 貼り付け（Ctrl+V / 右クリック）
------------------------------------------------------------
-- WezTerm の既定では Ctrl+V も右クリックも貼り付けにならない（既定は Ctrl+Shift+V / Shift+Insert）。
-- Claude Code は自分でクリップボードを読む（画像の貼り付けも Ctrl+V）ので、
-- Claude Code が動いているペインには Ctrl+V をそのまま渡し、それ以外は WezTerm が貼り付ける。
-- 右クリックも同じ動きにする（Claude Code のペインでは画像も貼れる）。
-- 判定は、ペインを包む tmux セッション（ユーザー変数 wez_tmux）で今動いているコマンド名を聞いて行う。
local function paste_or_pass_ctrl_v(window, pane)
  local session = pane:get_user_vars().wez_tmux
  if session and session ~= '' then
    local ok, out = wezterm.run_child_process {
      'wsl.exe', '-d', WSL_DISTRO, '--exec', 'tmux', 'display-message', '-p', '-t', session,
      '#{pane_current_command}',
    }
    if ok and out:match '^%s*claude%s*$' then
      window:perform_action(wezterm.action.SendKey { key = 'v', mods = 'CTRL' }, pane)
      return
    end
  end
  window:perform_action(wezterm.action.PasteFrom 'Clipboard', pane)
end

-- 右クリックで貼り付ける（Ctrl+V と同じ動き）。tmux がマウスを受け取っていても WezTerm 側で処理する（mouse_reporting = true）
config.mouse_bindings = {}
for _, reporting in ipairs { false, true } do
  table.insert(config.mouse_bindings, {
    event = { Down = { streak = 1, button = 'Right' } },
    mods = 'NONE',
    mouse_reporting = reporting,
    action = wezterm.action_callback(paste_or_pass_ctrl_v),
  })
  -- 離したときの信号も中のプログラムに渡さない
  table.insert(config.mouse_bindings, {
    event = { Up = { streak = 1, button = 'Right' } },
    mods = 'NONE',
    mouse_reporting = reporting,
    action = wezterm.action.Nop,
  })
end

config.keys = {
  -- Ctrl+V で貼り付け（Claude Code のペインには Ctrl+V をそのまま渡す）
  { key = 'v', mods = 'CTRL', action = wezterm.action_callback(paste_or_pass_ctrl_v) },
  -- 新しいタブは今のタブのフォルダーを引き継がず、いつも Ubuntu の /opt で開く
  {
    key = 't',
    mods = 'CTRL',
    action = wezterm.action.SpawnCommandInNewTab { domain = { DomainName = WSL_DOMAIN }, cwd = '/opt' },
  },
  { key = 'w', mods = 'CTRL', action = wezterm.action_callback(close_tab) },
  { key = 'w', mods = 'CTRL|SHIFT', action = wezterm.action_callback(close_tab) },
  { key = 't', mods = 'CTRL|SHIFT', action = wezterm.action_callback(reopen_tab) },
  -- Alt+Shift+L で起動メニューを開く（タブバーの + を右クリックでも可）
  {
    key = 'L',
    mods = 'ALT|SHIFT',
    action = wezterm.action.ShowLauncherArgs { flags = 'FUZZY|LAUNCH_MENU_ITEMS' },
  },
}

------------------------------------------------------------
-- タブバー / ステータス
------------------------------------------------------------
-- タブバーの文字だけ本文より小さくするため、fancy 表示を使う（retro 表示は本文と同じ大きさになる）
config.use_fancy_tab_bar = true
config.window_frame = {
  -- 小さい文字でもかすれないよう、少し太い Medium にする
  font = wezterm.font_with_fallback { { family = 'PlemolJP Console NF', weight = 'Medium' }, 'Consolas' },
  font_size = 10.0,
  -- タブの並ぶ帯の地の色（ウィンドウを選んでいるとき / いないとき）
  active_titlebar_bg = palette.bg_dark,
  inactive_titlebar_bg = palette.bg_dark,
}
-- タブ 1 つの最大の幅（半角の文字数。日本語は 1 文字で 2 つ分）。タブが多くて入りきらないときは自動で縮む
config.tab_max_width = 50
config.show_new_tab_button_in_tab_bar = true
config.status_update_interval = 1000

config.colors = {
  tab_bar = {
    -- 選んでいないタブも読めるよう、文字は明るめ、タブの地はバーより一段明るくして区切りを見せる
    background = palette.bg_dark,
    active_tab = { bg_color = palette.blue, fg_color = palette.bg_dark, intensity = 'Bold' },
    inactive_tab = { bg_color = '#24283b', fg_color = palette.fg },
    inactive_tab_hover = { bg_color = '#3b4261', fg_color = palette.fg },
    new_tab = { bg_color = palette.bg_dark, fg_color = palette.fg },
    new_tab_hover = { bg_color = '#3b4261', fg_color = palette.fg },
  },
}

-- タブ: 「番号: タイトル」。手動で付けたタブ名があればそちらを優先
-- claude-session などで名前を付けた tmux セッションを表示中なら、その名前も添える
-- Claude Code はタイトルの先頭に状態を表す記号（✳ など。作業中は別の記号に変わる）を付けるので、タブ名からは外す
local CLAUDE_TITLE_MARKS = { '·', '✢', '✳', '✶', '✻', '✽', '*' }
local function strip_claude_mark(title)
  for _, mark in ipairs(CLAUDE_TITLE_MARKS) do
    if title:sub(1, #mark) == mark then
      -- 記号の直後に空白があるときだけ外す（「*memo*」のような普通のタイトルは崩さない）
      local rest = title:sub(#mark + 1):gsub('^\u{FE0F}', '')
      local body = rest:match '^%s+(.+)$'
      if body then
        return body
      end
    end
  end
  return title
end

wezterm.on('format-tab-title', function(tab, _tabs, _panes, _cfg, _hover, max_width)
  local title = tab.tab_title
  if not title or #title == 0 then
    title = strip_claude_mark(tab.active_pane.title)
  end
  local session = tab.active_pane.user_vars.wez_tmux
  if session and session ~= '' and not session:find('^wez%-') then
    title = '[' .. session .. '] ' .. title
  end
  local prefix = ' ' .. (tab.tab_index + 1) .. ': '
  local room = math.max(max_width - #prefix - 1, 1)
  return prefix .. wezterm.truncate_right(title, room) .. ' '
end)

-- 右ステータス: カレントディレクトリ | ドメイン | 日時
wezterm.on('update-status', function(window, pane)
  local items = {}

  local cwd = pane:get_current_working_dir()
  if cwd then
    local path = type(cwd) == 'userdata' and cwd.file_path or tostring(cwd)
    path = path:gsub('^/home/[^/]+', '~')
    table.insert(items, { color = palette.blue, text = path })
  end

  table.insert(items, { color = palette.magenta, text = pane:get_domain_name() })
  table.insert(items, { color = palette.green, text = wezterm.strftime '%m/%d %H:%M' })

  local cells = {}
  for i, item in ipairs(items) do
    if i > 1 then
      table.insert(cells, { Foreground = { Color = palette.fg_dim } })
      table.insert(cells, { Text = ' | ' })
    end
    table.insert(cells, { Foreground = { Color = item.color } })
    table.insert(cells, { Text = item.text })
  end
  table.insert(cells, { Text = '  ' })

  window:set_right_status(wezterm.format(cells))

  save_snapshot()
end)

------------------------------------------------------------
-- 起動し直しても元のセッションで続ける
------------------------------------------------------------
-- 仕組み:
--   1. Ubuntu のペインは ~/.local/bin/wezterm-tmux が tmux のセッションで包む。
--      tmux は、表示中のセッション名をユーザー変数 wez_tmux で WezTerm に知らせる。
--   2. update-status のたびに「何番目のウィンドウの何番目のタブが、どのセッションか」を
--      SNAPSHOT_FILE に書き出す（save_snapshot）。
--   3. 起動時（gui-startup）にその記録を読み、まだ生きているセッションにつなぎ直す。
--   WSL は最後のターミナルを閉じると約 15 秒で止まり、tmux も消えるため、
--   起動時に WSL を止めないための常駐（sleep infinity）を 1 つ立てておく。

-- 今のタブ構成を記録する。中身が変わったときだけ書く。
-- 何も無いとき（tmux を使うペインが無いとき）は、前回の記録を消さないよう書かない。
function save_snapshot()
  local lines = {}
  for win_index, mux_window in ipairs(mux.all_windows()) do
    for tab_index, tab in ipairs(mux_window:tabs()) do
      for _, pane in ipairs(tab:panes()) do
        local session = pane:get_user_vars().wez_tmux
        if session and session ~= '' then
          table.insert(lines, win_index .. '\t' .. tab_index .. '\t' .. session)
        end
      end
    end
  end
  if #lines == 0 then
    return
  end
  local text = table.concat(lines, '\n') .. '\n'
  if wezterm.GLOBAL.tmux_snapshot == text then
    return
  end
  local f = io.open(SNAPSHOT_FILE, 'w')
  if f then
    f:write(text)
    f:close()
    wezterm.GLOBAL.tmux_snapshot = text
  end
end

local function read_snapshot()
  local f = io.open(SNAPSHOT_FILE, 'r')
  if not f then
    return {}
  end
  local entries = {}
  for line in f:lines() do
    local win, tab, session = line:match '^(%d+)\t(%d+)\t(.+)$'
    if win then
      table.insert(entries, { win = win, tab = tab, session = session })
    end
  end
  f:close()
  return entries
end

-- 記録どおりにウィンドウ・タブを開き、生きているセッションにつなぎ直す。
-- 同じタブに複数のペインがあった場合は右に分割して並べる（分割の形までは戻らない）。
local function restore_sessions()
  local entries = read_snapshot()
  if #entries == 0 then
    return {}
  end

  local ok, out = wezterm.run_child_process {
    'wsl.exe', '-d', WSL_DISTRO, '--exec', 'tmux', 'list-sessions', '-F', '#{session_name}',
  }
  if not ok then
    return {}
  end
  local alive = {}
  for name in out:gmatch '[^\r\n]+' do
    alive[name] = true
  end

  -- 記録に無い wez- セッション（タブを閉じたもの）のうち、どこからも見られていないものを片付ける
  local gc = { 'wsl.exe', '-d', WSL_DISTRO, '--exec', TMUX_WRAPPER, 'gc' }
  for _, entry in ipairs(entries) do
    table.insert(gc, entry.session)
  end
  wezterm.run_child_process(gc)

  local windows, window_by_key, pane_by_key = {}, {}, {}
  for _, entry in ipairs(entries) do
    if alive[entry.session] then
      local spawn = {
        domain = { DomainName = WSL_DOMAIN },
        args = { TMUX_WRAPPER, 'attach', entry.session },
      }
      local tab_key = entry.win .. ':' .. entry.tab
      local window = window_by_key[entry.win]
      if not window then
        local _, pane, new_window = mux.spawn_window(spawn)
        window_by_key[entry.win] = new_window
        pane_by_key[tab_key] = pane
        table.insert(windows, new_window)
      elseif not pane_by_key[tab_key] then
        local _, pane = window:spawn_tab(spawn)
        pane_by_key[tab_key] = pane
      else
        spawn.direction = 'Right'
        pane_by_key[tab_key] = pane_by_key[tab_key]:split(spawn)
      end
    end
  end
  return windows
end

wezterm.on('gui-startup', function(cmd)
  -- WSL を止めないための常駐。flock で 1 つだけに保ち、WezTerm を閉じても残る
  wezterm.background_child_process {
    'wsl.exe', '-d', WSL_DISTRO, '--exec',
    'flock', '-n', '/tmp/wezterm-wsl-keepalive.lock', 'sleep', 'infinity',
  }

  local windows = {}
  if cmd and cmd.args then
    -- 起動時にコマンドを指定されたときは、復元せずにそれだけを開く
    local _, _, window = mux.spawn_window(cmd)
    table.insert(windows, window)
  else
    windows = restore_sessions()
    if #windows == 0 then
      local _, _, window = mux.spawn_window(cmd or {})
      table.insert(windows, window)
    end
  end

  -- 起動時にウィンドウを最大化する
  for _, window in ipairs(windows) do
    window:gui_window():maximize()
  end
end)

return config

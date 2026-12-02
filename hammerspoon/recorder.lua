-- Screen Recorder Notch: 画面の端に貼りつく黒いサイドノッチ。
-- マウスを端へ寄せると「録画」と「録音」の2ボタンがスッと出て、
-- 押すだけで軽量な画面録画（5MB以下）や会議・面接の音声録音（自分＋相手の声・10MB以下）ができ、
-- 終わると自動でクリップボードへコピーしてすぐ Cmd+V で貼り付けできる。
--   待機: 端に細い黒い線だけ。カーソルを寄せるとノッチが開く。
--   録画クリック: 画面録画の開始（無音・5MB以下）／録画中にもう一度押すと停止して自動コピー。
--     option+クリック: 自分のマイク音声付きで画面録画（default_voice=true 時は逆）。
--   録音クリック: 音声録音の開始（自分の声＋相手の声・80分まで16k MP3・10MB以下）／もう一度押すと停止して自動コピー。
--   cmd+クリック: 保存フォルダを Finder で開く。
--   長押し（0.25秒）またはドラッグ: 上下・左右の端へ自由に移動し、位置を記憶する。
--   ctrl+option+cmd+R: 画面録画の開始/停止。外から: open -g "hammerspoon://rec-toggle"
--   ctrl+option+cmd+A: 音声録音の開始/停止。外から: open -g "hammerspoon://audio-toggle"

local M = {}
local HOME = os.getenv("HOME")
local BASE = debug.getinfo(1, "S").source:sub(2):match("^(.*)/hammerspoon/[^/]+$") or (HOME .. "/Projects/work-recorder")

local function loadConfig()
  local f = io.open(BASE .. "/config.json", "r")
  if not f then return {} end
  local body = f:read("*a"); f:close()
  local ok, c = pcall(hs.json.decode, body)
  return (ok and type(c) == "table") and c or {}
end
local CONFIG = loadConfig()
local ROOT = (CONFIG.recordings_dir or "~/Movies/WorkRecorder"):gsub("^~", HOME)
local MAX_MB = tonumber(CONFIG.max_size_mb) or 4.5
local AUDIO_MAX_MB = tonumber(CONFIG.audio_max_size_mb) or 9.5
local AUDIO_BITRATE = tonumber(CONFIG.audio_bitrate_kbps) or 16
local DEFAULT_VOICE = CONFIG.default_voice == true
local SHOW_CLICKS = CONFIG.show_clicks ~= false

---------------------------------------------------------------- 言語 (ja / en)
local function detectLang()
  local forced = CONFIG.ui_language
  if forced == "ja" or forced == "en" then return forced end
  local ok, langs = pcall(function() return hs.host.locale.preferredLanguages() end)
  local first = ok and type(langs) == "table" and langs[1] or ""
  return tostring(first):lower():match("^ja") and "ja" or "en"
end
local LANG = detectLang()
local STR = {
  ja = {
    saving = "保存中", shrinking = "軽量化", record = "録画", audio = "録音", copied = "コピー済",
    tip_saving = "録画を止めています",
    tip_shrinking = "5MB以下に軽量化しています...",
    tip_stop = "押して録画を止める（自動でコピー）",
    tip_start = DEFAULT_VOICE
      and "押して録画（声あり）・optionで無音・cmdでフォルダ"
      or "押して録画・optionで声あり・cmdでフォルダ",
    tip_copied = "コピー済み（%s）・そのまま Cmd+V で貼り付けできます",
    tip_audio_saving = "録音を止めています",
    tip_audio_shrinking = "10MB以下に軽量化しています...",
    tip_audio_stop = "押して録音を止める（自動でコピー）",
    tip_audio_start = "押して録音（自分＋相手の声・自動コピー）・cmdでフォルダ",
    tip_audio_copied = "音声コピー済み（%s）・そのまま Cmd+V で貼り付けできます",
    n_copied = "録画をコピーしました（%s）",
    n_copied_body = "そのまま Cmd+V で貼り付けできます（%s）",
    n_copy_fail = "録画を保存しました（コピー失敗）",
    n_copy_fail_body = "保存先: %s",
    n_prep_fail = "録画の軽量化に失敗しました",
    n_prep_fail_body = "%s",
    n_nosave = "録画が保存されませんでした",
    n_nosave_body = "画面収録の許可（システム設定 > プライバシーとセキュリティ > 画面収録）で Hammerspoon を入にしてください",
    n_nostart = "録画を始められませんでした",
    n_nostart_body = "rec-run.sh が起動しません",
    n_aud_copied = "録音をコピーしました（%s）",
    n_aud_copied_body = "そのまま Cmd+V で貼り付けできます（%s）",
    n_aud_copied_split = "録音をコピーしました（%s・全%d分割の1本目）",
    n_aud_copied_split_body = "クリックで全ファイルを開きます（%s）",
    n_aud_copy_fail = "録音を保存しました（コピー失敗）",
    n_aud_prep_fail = "録音の軽量化に失敗しました",
    n_aud_nosave = "録音が保存されませんでした",
    n_aud_nosave_body = "画面収録とマイクの許可（システム設定 > プライバシーとセキュリティ）で Hammerspoon を入にしてください",
    n_aud_nostart = "録音を始められませんでした",
    n_aud_nostart_body = "audio-run.sh が起動しません",
    n_busy_other = "別の収録が動いています",
    n_busy_other_body = "いま動いている録画・録音を止めてから押してください",
  },
  en = {
    saving = "Saving", shrinking = "Shrinking", record = "Record", audio = "Audio", copied = "Copied",
    tip_saving = "Stopping recording...",
    tip_shrinking = "Compressing under 5MB...",
    tip_stop = "Click to stop and copy video",
    tip_start = DEFAULT_VOICE
      and "Click to record (with voice) - option for silent - cmd for folder"
      or "Click to record - option for voice - cmd for folder",
    tip_copied = "Copied (%s) - press Cmd+V to paste",
    tip_audio_saving = "Stopping audio...",
    tip_audio_shrinking = "Compressing under 10MB...",
    tip_audio_stop = "Click to stop and copy audio",
    tip_audio_start = "Click to record audio (mic + system, auto copy) - cmd for folder",
    tip_audio_copied = "Audio copied (%s) - press Cmd+V to paste",
    n_copied = "Recording copied (%s)",
    n_copied_body = "Ready to paste with Cmd+V (%s)",
    n_copy_fail = "Recording saved (clipboard failed)",
    n_copy_fail_body = "Saved to: %s",
    n_prep_fail = "Video compression failed",
    n_prep_fail_body = "%s",
    n_nosave = "Recording was not saved",
    n_nosave_body = "Turn on Hammerspoon in System Settings > Privacy & Security > Screen Recording",
    n_nostart = "Could not start recording",
    n_nostart_body = "rec-run.sh failed to launch",
    n_aud_copied = "Audio copied (%s)",
    n_aud_copied_body = "Ready to paste with Cmd+V (%s)",
    n_aud_copied_split = "Audio copied (%s, part 1 of %d)",
    n_aud_copied_split_body = "Click to reveal all parts (%s)",
    n_aud_copy_fail = "Audio saved (clipboard failed)",
    n_aud_prep_fail = "Audio compression failed",
    n_aud_nosave = "Audio was not saved",
    n_aud_nosave_body = "Allow Screen Recording and Microphone for Hammerspoon in System Settings",
    n_aud_nostart = "Could not start audio recording",
    n_aud_nostart_body = "audio-run.sh failed to launch",
    n_busy_other = "Another recording is active",
    n_busy_other_body = "Stop the active recording first",
  },
}
local function T(key, ...)
  local s = STR[LANG][key] or STR.en[key] or key
  if select("#", ...) > 0 then return string.format(s, ...) end
  return s
end

local INGEST = BASE .. "/scripts/ingest.sh"
local AUDIO_RUN = BASE .. "/scripts/audio-run.sh"
local INGEST_AUDIO = BASE .. "/scripts/ingest-audio.sh"

local rec = nil            -- { task, tmpDir, outPath, started, voice, stopping }
local busy = 0             -- 動画軽量化中の本数
local copiedFlash = nil    -- { path, sizeText, timer } 完了直後の緑表示（5秒間）
local lastCopied = nil     -- 直近コピーした動画の情報

local aud = nil            -- { task, tmpDir, outBase, started, stopping }
local audBusy = 0          -- 音声軽量化中の本数
local audCopiedFlash = nil -- { path, sizeText, timer } 完了直後の緑表示（5秒間）
local lastAudioCopied = nil

local start, stop
local startAudio, stopAudio

local function fmt(s) return string.format("%d:%02d", s // 60, s % 60) end
local function clamp(v, a, b) return math.max(a, math.min(b, v)) end

local function formatBytes(bytes)
  local n = tonumber(bytes) or 0
  if n >= 1024 * 1024 then
    return string.format("%.1fMB", n / (1024 * 1024))
  end
  return string.format("%dKB", math.max(1, math.floor(n / 1024 + 0.5)))
end

local function copyFileToClipboard(path)
  local encoded = path:gsub("([^%w%-%._~/])", function(c)
    return string.format("%%%02X", string.byte(c))
  end)
  hs.pasteboard.clearContents()
  return hs.pasteboard.writeObjects({ url = "file://" .. encoded })
end

local function notify(title, body, revealPath)
  local n = hs.notify.new(function()
    if revealPath then
      hs.execute("open -R " .. string.format("%q", revealPath))
    end
  end, { title = title, informativeText = body })
  n:send()
end

---------------------------------------------------------------- 見た目の定数
local K = 0.5523            -- 円の4分の1を3次曲線で描く係数
local H = 120               -- 2ボタン（上：録画／下：録音）のコンパクトな高さ
local OPEN_W, REST_W = 54, 6
local FILLET = 10           -- 縁から反って出る凹の角
local BLACK = { red = 0.04, green = 0.04, blue = 0.05, alpha = 1 }
local GRAY = { white = 0.62 }
local RED = { red = 0.96, green = 0.23, blue = 0.21 }
local BLUE = { red = 0.24, green = 0.67, blue = 1.0 }
local GREEN = { red = 0.36, green = 0.80, blue = 0.45 }
local DIM = { white = 0.28 }
local PAD = 16              -- つまんでいる間の伸び縮みの余白

local side = hs.settings.get("workrec.side") or "right"
local yfrac = hs.settings.get("workrec.yfrac") or 0.42

local notch = hs.canvas.new({ x = 0, y = 0, w = REST_W, h = H + 20 })
local tip = hs.canvas.new({ x = 0, y = 0, w = 10, h = 10 })
local width = REST_W
local target = REST_W
local anim = nil
local hovering = false
local pulse = 0
local fillet = FILLET
local mode = "docked"       -- docked / floating
local float = { x = 0, y = 0, sx = 1, sy = 1, vx = 0, vy = 0 }
local drawnW = nil

local cachedScreenFrame = nil
local function screenFrame()
  if not cachedScreenFrame then
    cachedScreenFrame = hs.screen.primaryScreen():fullFrame()
  end
  return cachedScreenFrame
end

local function centerY(f, T)
  return clamp(f.y + f.h * yfrac, f.y + 30 + T / 2, f.y + f.h - 8 - T / 2)
end

-- 右端に貼りつく形: 画面の縁から内へ丸く反って（凹の角）出て、外側の角は丸い（凸の角）。左端は左右反転
local function shape(w, rf)
  local r = math.min(rf, w / 2)
  local R = math.min(15, w - r)
  local T = H + 2 * FILLET
  local top = FILLET - r
  local pts = {
    { x = w, y = top },
    { x = w - r, y = top + r, c1x = w, c1y = top + K * r, c2x = w - r + K * r, c2y = top + r },
    { x = R, y = FILLET },
    { x = 0, y = FILLET + R, c1x = R - K * R, c1y = FILLET, c2x = 0, c2y = FILLET + R - K * R },
    { x = 0, y = FILLET + H - R },
    { x = R, y = FILLET + H, c1x = 0, c1y = FILLET + H - R + K * R, c2x = R - K * R, c2y = FILLET + H },
    { x = w - r, y = FILLET + H },
    { x = w, y = FILLET + H + r, c1x = w - r + K * r, c1y = FILLET + H, c2x = w, c2y = FILLET + H + r - K * r },
  }
  if side == "left" then
    for _, p in ipairs(pts) do
      p.x = w - p.x
      if p.c1x then p.c1x = w - p.c1x; p.c2x = w - p.c2x end
    end
  end
  return pts, T
end

local function blob(cw, ch, sx, sy)
  local w, h = OPEN_W * sx, (H + 8) * sy
  local x, y = (cw - w) / 2, (ch - h) / 2
  return { type = "rectangle", frame = { x = x, y = y, w = w, h = h },
    roundedRectRadii = { xRadius = math.min(24, w / 2), yRadius = math.min(24, w / 2) },
    action = "fill", fillColor = BLACK, trackMouseDown = true, id = "body" }
end

local function ring(id, cx, cy, color, frac)
  local out = {
    { id = id, type = "circle", center = { x = cx, y = cy }, radius = 15, action = "fill",
      fillColor = { white = 1, alpha = 0.001 }, trackMouseEnterExit = true, trackMouseDown = true },
    { type = "circle", center = { x = cx, y = cy }, radius = 12.5, action = "stroke",
      strokeColor = DIM, strokeWidth = 2.5 },
  }
  if frac and frac > 0 then
    table.insert(out, { type = "arc", center = { x = cx, y = cy }, radius = 12.5, startAngle = 0,
      endAngle = 360 * math.min(frac, 1), action = "stroke", strokeColor = color, strokeWidth = 2.5,
      arcRadii = false })
  end
  return out
end

local function label(text, cx, y, color)
  return { type = "text", text = hs.styledtext.new(text, { font = { size = 9 },
    color = color or GRAY, paragraphStyle = { alignment = "center" } }),
    frame = { x = cx - 27, y = y, w = 54, h = 12 } }
end

local function checkmark(els, cx, cy)
  table.insert(els, { type = "segments", closed = false, action = "stroke",
    strokeColor = GREEN, strokeWidth = 2.2, strokeCapStyle = "round", strokeJoinStyle = "round",
    coordinates = {
      { x = cx - 5, y = cy + 0.5 },
      { x = cx - 1.5, y = cy + 4 },
      { x = cx + 5.5, y = cy - 3.5 },
    } })
end

-- 録音待機アイコン（小さなマイク図形）
local function micIcon(els, cx, cy, color)
  -- マイク本体カプセル
  table.insert(els, { type = "rectangle", frame = { x = cx - 3, y = cy - 6.5, w = 6, h = 8.5 },
    roundedRectRadii = { xRadius = 3, yRadius = 3 }, action = "fill", fillColor = color })
  -- 下の受けU字
  table.insert(els, { type = "arc", center = { x = cx, y = cy - 1 }, radius = 5.5,
    startAngle = 90, endAngle = 270, action = "stroke", strokeColor = color, strokeWidth = 1.6,
    arcRadii = false })
  -- 脚
  table.insert(els, { type = "segments", closed = false, action = "stroke",
    strokeColor = color, strokeWidth = 1.6, strokeCapStyle = "round",
    coordinates = { { x = cx, y = cy + 4.5 }, { x = cx, y = cy + 7.2 } } })
end

-- ボタン2つ（上：録画／下：録音）を描く
local function buttons(els, cx, top)
  local y1 = top + 27
  local y2 = top + 82

  -- 上: 録画ボタン
  if rec and rec.stopping then
    for _, e in ipairs(ring("rec", cx, y1, GRAY, (pulse % (2 * math.pi)) / (2 * math.pi))) do table.insert(els, e) end
    table.insert(els, label(T("saving"), cx, y1 + 17))
  elseif rec then
    local glow = 0.55 + 0.45 * math.abs(math.sin(pulse))
    for _, e in ipairs(ring("rec", cx, y1, RED, 1)) do table.insert(els, e) end
    table.insert(els, { type = "rectangle", frame = { x = cx - 5, y = y1 - 5, w = 10, h = 10 },
      roundedRectRadii = { xRadius = 2, yRadius = 2 }, action = "fill",
      fillColor = { red = RED.red, green = RED.green, blue = RED.blue, alpha = glow } })
    table.insert(els, label(fmt(math.floor(hs.timer.secondsSinceEpoch() - rec.started)), cx, y1 + 17, RED))
  elseif busy > 0 then
    for _, e in ipairs(ring("rec", cx, y1, GRAY, (pulse % (2 * math.pi)) / (2 * math.pi))) do table.insert(els, e) end
    table.insert(els, label(T("shrinking"), cx, y1 + 17))
  elseif copiedFlash then
    for _, e in ipairs(ring("rec", cx, y1, GREEN, 1)) do table.insert(els, e) end
    checkmark(els, cx, y1)
    table.insert(els, label(copiedFlash.sizeText or T("copied"), cx, y1 + 17, GREEN))
  else
    for _, e in ipairs(ring("rec", cx, y1, RED, 0)) do table.insert(els, e) end
    table.insert(els, { type = "circle", center = { x = cx, y = y1 }, radius = 6, action = "fill", fillColor = RED })
    table.insert(els, label(T("record"), cx, y1 + 17))
  end

  -- 下: 録音ボタン（自分＋相手の声・16k MP3・10MB以下・自動コピー）
  if aud and aud.stopping then
    for _, e in ipairs(ring("audio", cx, y2, GRAY, (pulse % (2 * math.pi)) / (2 * math.pi))) do table.insert(els, e) end
    table.insert(els, label(T("saving"), cx, y2 + 17))
  elseif aud then
    local glow = 0.55 + 0.45 * math.abs(math.sin(pulse))
    for _, e in ipairs(ring("audio", cx, y2, BLUE, 1)) do table.insert(els, e) end
    table.insert(els, { type = "rectangle", frame = { x = cx - 5, y = y2 - 5, w = 10, h = 10 },
      roundedRectRadii = { xRadius = 2, yRadius = 2 }, action = "fill",
      fillColor = { red = BLUE.red, green = BLUE.green, blue = BLUE.blue, alpha = glow } })
    table.insert(els, label(fmt(math.floor(hs.timer.secondsSinceEpoch() - aud.started)), cx, y2 + 17, BLUE))
  elseif audBusy > 0 then
    for _, e in ipairs(ring("audio", cx, y2, BLUE, (pulse % (2 * math.pi)) / (2 * math.pi))) do table.insert(els, e) end
    table.insert(els, label(T("shrinking"), cx, y2 + 17))
  elseif audCopiedFlash then
    for _, e in ipairs(ring("audio", cx, y2, GREEN, 1)) do table.insert(els, e) end
    checkmark(els, cx, y2)
    table.insert(els, label(audCopiedFlash.sizeText or T("copied"), cx, y2 + 17, GREEN))
  else
    for _, e in ipairs(ring("audio", cx, y2, BLUE, 0)) do table.insert(els, e) end
    micIcon(els, cx, y2, BLUE)
    table.insert(els, label(T("audio"), cx, y2 + 17))
  end

  return y1, y2
end

local Y1 = FILLET + 27
local Y2 = FILLET + 82

local function draw()
  local f = screenFrame()
  if mode == "floating" then
    local cw, ch = OPEN_W + 2 * PAD, H + 8 + 2 * PAD
    notch:frame({ x = math.floor(float.x - cw / 2), y = math.floor(float.y - ch / 2), w = cw, h = ch })
    local els = { blob(cw, ch, float.sx, float.sy) }
    buttons(els, cw / 2, (ch - (H + 8) * float.sy) / 2 + 4 * float.sy)
    notch:replaceElements(els)
    drawnW = nil
    return
  end
  local pts, T = shape(width, fillet)
  local cy = centerY(f, T)
  local x = side == "left" and f.x or (f.x + f.w - width)
  local newFrame = { x = x, y = math.floor(cy - T / 2), w = width, h = T }
  local growing = drawnW == nil or width >= drawnW
  if not growing then notch:frame(newFrame) end
  local els = {
    { id = "body", type = "segments", closed = true, coordinates = pts, action = "fill", fillColor = BLACK,
      trackMouseDown = true },
  }
  if width >= OPEN_W * 0.8 then
    buttons(els, side == "left" and (width / 2 - 1) or (width / 2 + 1), FILLET)
  end
  notch:replaceElements(els)
  if growing then notch:frame(newFrame) end
  drawnW = width
end

local function animateTo(w)
  target = w
  if anim then return end
  anim = hs.timer.doEvery(1 / 60, function()
    if mode ~= "docked" then return end
    local d = target - width
    if math.abs(d) <= 1 then
      width = target
      anim:stop(); anim = nil
    else
      local step = d * 0.3
      if step > 0 then step = math.max(1, math.floor(step)) else step = math.min(-1, math.ceil(step)) end
      width = width + step
    end
    draw()
  end)
end

local function showTip(text, cy)
  if mode ~= "docked" then return end
  local nf = notch:frame()
  local st = hs.styledtext.new(text, { font = { size = 12 }, color = { white = 0.95 } })
  local sz = hs.drawing.getTextDrawingSize(st)
  local w, h = sz.w + 24, 30
  local onLeft = side == "left"
  tip:frame({ x = onLeft and (nf.x + nf.w + 4) or (nf.x - w - 10), y = nf.y + cy - h / 2, w = w + 6, h = h })
  local bx = onLeft and 6 or 0
  local tri = onLeft
    and { { x = 7, y = h / 2 - 6 }, { x = 0, y = h / 2 }, { x = 7, y = h / 2 + 6 } }
    or { { x = w - 1, y = h / 2 - 6 }, { x = w + 6, y = h / 2 }, { x = w - 1, y = h / 2 + 6 } }
  tip:replaceElements(
    { type = "rectangle", frame = { x = bx, y = 0, w = w, h = h }, roundedRectRadii = { xRadius = 9, yRadius = 9 },
      action = "fill", fillColor = BLACK },
    { type = "segments", closed = true, action = "fill", fillColor = BLACK, coordinates = tri },
    { type = "text", text = st, frame = { x = bx + 12, y = (h - sz.h) / 2, w = sz.w + 4, h = sz.h + 2 } }
  )
  tip:show()
end

local closeTimer = nil
local function wantOpen()
  return hovering
    or rec ~= nil or busy > 0 or copiedFlash ~= nil
    or aud ~= nil or audBusy > 0 or audCopiedFlash ~= nil
end
local function settle()
  if closeTimer then closeTimer:stop(); closeTimer = nil end
  if mode ~= "docked" then return end
  if wantOpen() then
    animateTo(OPEN_W)
  else
    closeTimer = hs.timer.doAfter(1.0, function()
      closeTimer = nil
      if not wantOpen() and mode == "docked" then tip:hide(); animateTo(REST_W) end
    end)
  end
end

---------------------------------------------------------------- つまむ・運ぶ・吸い寄せる
local press = nil
local spring = nil
local moveFloat

local function dockedCenter(f, s)
  local T = H + 2 * FILLET
  local cx = s == "left" and (f.x + OPEN_W / 2) or (f.x + f.w - OPEN_W / 2)
  return cx, centerY(f, T)
end

local function snap()
  local f = screenFrame()
  side = (float.x < f.x + f.w / 2) and "left" or "right"
  yfrac = clamp((float.y - f.y) / f.h, 0.05, 0.95)
  hs.settings.set("workrec.side", side)
  hs.settings.set("workrec.yfrac", yfrac)
  local tx, ty = dockedCenter(f, side)
  if spring then spring:stop() end
  spring = hs.timer.doEvery(1 / 60, function()
    float.vx = (float.vx + (tx - float.x) * 0.11) * 0.74
    float.vy = (float.vy + (ty - float.y) * 0.11) * 0.74
    float.x = float.x + float.vx
    float.y = float.y + float.vy
    local sp = math.sqrt(float.vx ^ 2 + float.vy ^ 2)
    local along = sp > 0.01 and math.abs(float.vx) / sp or 0
    local s = clamp(sp / 45, 0, 0.3)
    float.sx = 1 + s * along - s * 0.5 * (1 - along)
    float.sy = 1 + s * (1 - along) - s * 0.5 * along
    if math.abs(tx - float.x) < 0.8 and math.abs(ty - float.y) < 0.8 and sp < 0.8 then
      spring:stop(); spring = nil
      mode = "docked"; width = OPEN_W; drawnW = nil; fillet = 0
      local grow
      grow = hs.timer.doEvery(1 / 60, function()
        fillet = math.min(FILLET, fillet + 1.2)
        draw()
        if fillet >= FILLET then grow:stop() end
      end)
      draw()
      hovering = false
      settle()
      return
    end
    moveFloat()
  end)
end

local function beginDrag()
  press.dragging = true
  if closeTimer then closeTimer:stop(); closeTimer = nil end
  if anim then anim:stop(); anim = nil end
  tip:hide()
  mode = "floating"
  float.x, float.y = press.cx, press.cy
  float.vx, float.vy = 0, 0
  float.sx, float.sy = 1.08, 1.08
  press.offX, press.offY = press.x0 - press.cx, press.y0 - press.cy
  draw()
end

moveFloat = function()
  local cw, ch = OPEN_W + 2 * PAD, H + 8 + 2 * PAD
  notch:topLeft({ x = math.floor(float.x - cw / 2), y = math.floor(float.y - ch / 2) })
  local w, h = OPEN_W * float.sx, (H + 8) * float.sy
  notch[1].frame = { x = (cw - w) / 2, y = (ch - h) / 2, w = w, h = h }
end

local function openFolder()
  hs.fs.mkdir(ROOT)
  hs.execute("open " .. string.format("%q", ROOT))
end

local function click(id)
  tip:hide()
  local mods = hs.eventtap.checkKeyboardModifiers()
  if mods.cmd then
    openFolder()
    return
  end
  if id == "rec" then
    if rec then
      stop()
    elseif aud then
      notify(T("n_busy_other"), T("n_busy_other_body"))
    else
      local voice = mods.alt and (not DEFAULT_VOICE) or DEFAULT_VOICE
      start(voice)
    end
  elseif id == "audio" then
    if aud then
      stopAudio()
    elseif rec then
      notify(T("n_busy_other"), T("n_busy_other_body"))
    else
      startAudio()
    end
  elseif id == "body" then
    if rec then
      stop()
    elseif aud then
      stopAudio()
    end
  end
end

local function onPress(id)
  if press and press.timer then press.timer:stop() end
  local m = hs.mouse.absolutePosition()
  local nf = notch:frame()
  press = { id = id, t0 = hs.timer.secondsSinceEpoch(), x0 = m.x, y0 = m.y, dragging = false }
  if mode == "docked" then
    press.cx = side == "left" and (nf.x + OPEN_W / 2) or (nf.x + nf.w - OPEN_W / 2)
    press.cy = nf.y + nf.h / 2
  else
    press.cx, press.cy = float.x, float.y
  end
  press.timer = hs.timer.doEvery(1 / 60, function()
    local p = press
    if not p then return end
    local held = hs.eventtap.checkMouseButtons().left
    local m2 = hs.mouse.absolutePosition()
    local moved = math.abs(m2.x - p.x0) + math.abs(m2.y - p.y0)
    if not held then
      p.timer:stop(); press = nil
      if p.dragging then snap() elseif hs.timer.secondsSinceEpoch() - p.t0 < 0.5 then click(p.id) end
      return
    end
    if not p.dragging and (moved >= 5 or hs.timer.secondsSinceEpoch() - p.t0 >= 0.25) then beginDrag() end
    if p.dragging then
      local nx, ny = m2.x - p.offX, m2.y - p.offY
      float.vx = float.vx * 0.5 + (nx - float.x) * 0.5
      float.vy = float.vy * 0.5 + (ny - float.y) * 0.5
      float.x, float.y = nx, ny
      local sp = math.sqrt(float.vx ^ 2 + float.vy ^ 2)
      local along = sp > 0.01 and math.abs(float.vx) / sp or 0
      local s = clamp(sp / 40, 0, 0.3)
      float.sx = 1.04 + s * along - s * 0.5 * (1 - along)
      float.sy = 1.04 + s * (1 - along) - s * 0.5 * along
      moveFloat()
    end
  end)
end

notch:level(hs.canvas.windowLevels.overlay)
notch:behavior({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
notch:clickActivating(false)
notch:canvasMouseEvents(false, false, true, false)
tip:level(hs.canvas.windowLevels.overlay)
tip:behavior({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
tip:clickActivating(false)

notch:mouseCallback(function(_, msg, id)
  if id == "_canvas_" then
    if mode ~= "docked" then return end
    if msg == "mouseEnter" then
      hovering = true
      settle()
    elseif msg == "mouseExit" then
      tip:hide()
    end
    return
  end
  if msg == "mouseDown" then
    onPress(id)
  elseif msg == "mouseEnter" and not press and id == "rec" then
    if rec then
      showTip(rec.stopping and T("tip_saving") or T("tip_stop"), Y1)
    elseif busy > 0 then
      showTip(T("tip_shrinking"), Y1)
    elseif copiedFlash then
      showTip(T("tip_copied", copiedFlash.sizeText), Y1)
    else
      showTip(T("tip_start"), Y1)
    end
  elseif msg == "mouseEnter" and not press and id == "audio" then
    if aud then
      showTip(aud.stopping and T("tip_audio_saving") or T("tip_audio_stop"), Y2)
    elseif audBusy > 0 then
      showTip(T("tip_audio_shrinking"), Y2)
    elseif audCopiedFlash then
      showTip(T("tip_audio_copied", audCopiedFlash.sizeText), Y2)
    else
      showTip(T("tip_audio_start"), Y2)
    end
  elseif msg == "mouseExit" then
    tip:hide()
  end
end)

-- アニメーション用タイマーは録画・録音・軽量化中だけ動かし、普段は完全停止して CPU 負荷を抑える
local motion = nil
local function syncMotion()
  local need = (rec ~= nil) or (busy > 0) or (aud ~= nil) or (audBusy > 0)
  if need then
    if not motion then
      motion = hs.timer.doEvery(1 / 12, function()
        if not rec and busy <= 0 and not aud and audBusy <= 0 then
          motion:stop(); motion = nil
          return
        end
        pulse = pulse + 0.35
        if mode == "docked" and width > REST_W + 1 then draw() end
      end)
    end
  elseif motion then
    motion:stop(); motion = nil
  end
end

-- 端の見張り: 外付け画面を並べていても取りこぼさず、ボタンへ向かう動きで引っ込まないゆとりを持たせる
-- 普段のCPU消費を抑えるため 0.15秒間隔＋マウス静止時は早期リターン＋画面サイズをキャッシュ
local lastMx, lastMy = nil, nil
local edgeWatch = hs.timer.doEvery(0.15, function()
  if mode ~= "docked" or press then return end
  local m = hs.mouse.absolutePosition()
  if not hovering and m.x == lastMx and m.y == lastMy then return end
  lastMx, lastMy = m.x, m.y
  local f = screenFrame()
  if hovering then
    local nf = notch:frame()
    local outX
    if side == "left" then
      outX = m.x < f.x - 4 or m.x > f.x + OPEN_W + 36
    else
      outX = m.x < f.x + f.w - OPEN_W - 36 or m.x > f.x + f.w + 4
    end
    if outX or m.y < nf.y - 24 or m.y > nf.y + nf.h + 24 then
      hovering = false
      tip:hide()
      settle()
    end
    return
  end
  local T = H + 2 * FILLET
  local cy = centerY(f, T)
  if math.abs(m.y - cy) > T / 2 then return end
  local near = side == "left" and (m.x >= f.x and m.x <= f.x + 6) or (m.x <= f.x + f.w and m.x >= f.x + f.w - 6)
  if near then
    hovering = true
    settle()
  end
end)

local screenWatch = hs.screen.watcher.new(function()
  cachedScreenFrame = nil
  if mode == "docked" then draw() end
end):start()

---------------------------------------------------------------- 画面録画・軽量化・自動コピー
local function flashCopied(path, sizeText)
  if copiedFlash and copiedFlash.timer then copiedFlash.timer:stop() end
  copiedFlash = { path = path, sizeText = sizeText }
  copiedFlash.timer = hs.timer.doAfter(5.0, function()
    copiedFlash = nil
    draw()
    settle()
  end)
  draw()
  settle()
end

local function runIngest(tmpDir, outPath, voice)
  busy = busy + 1
  syncMotion()
  settle()
  draw()
  local args = { tmpDir, outPath, "--max-mb", tostring(MAX_MB) }
  if not voice then table.insert(args, "--no-voice") end
  local t = hs.task.new(INGEST, function(code, out, err)
    busy = math.max(0, busy - 1)
    syncMotion()
    if code == 0 then
      local savedPath, bytes, dur = (out or ""):match("OK\t([^\t\r\n]+)\t(%d+)\t(%d+)")
      savedPath = savedPath or outPath
      local sizeText = formatBytes(bytes)
      local baseName = savedPath:match("([^/]+)$") or savedPath
      local copied = copyFileToClipboard(savedPath)
      lastCopied = {
        path = savedPath,
        bytes = tonumber(bytes) or 0,
        sizeText = sizeText,
        duration = tonumber(dur) or 0,
        copied = copied,
        at = os.date("%Y-%m-%dT%H:%M:%S"),
      }
      if copied then
        flashCopied(savedPath, sizeText)
        notify(T("n_copied", sizeText), T("n_copied_body", baseName), savedPath)
      else
        draw()
        settle()
        notify(T("n_copy_fail"), T("n_copy_fail_body", savedPath), savedPath)
      end
    else
      draw()
      settle()
      local msg = (err or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 140)
      notify(T("n_prep_fail"), T("n_prep_fail_body", msg ~= "" and msg or outPath))
    end
  end, args)
  if not t:start() then
    busy = math.max(0, busy - 1)
    syncMotion()
    draw()
    settle()
    notify(T("n_prep_fail"), T("n_prep_fail_body", "ingest.sh"))
  end
end

start = function(voice)
  if rec or aud then return end
  if copiedFlash and copiedFlash.timer then copiedFlash.timer:stop() end
  copiedFlash = nil
  local id = os.date("%Y-%m-%d_%H%M%S")
  local tmpRoot = ROOT .. "/.tmp"
  local tmpDir = tmpRoot .. "/" .. id
  local outPath = ROOT .. "/" .. id .. ".mp4"
  hs.fs.mkdir(ROOT); hs.fs.mkdir(tmpRoot); hs.fs.mkdir(tmpDir)

  local args = { tmpDir }
  if voice then table.insert(args, "--mic"); table.insert(args, "default") end
  table.insert(args, "-v")
  if SHOW_CLICKS then table.insert(args, "-k") end
  table.insert(args, "-x")
  table.insert(args, tmpDir .. "/raw.mov")

  local task = hs.task.new(BASE .. "/scripts/rec-run.sh", function()
    local r = rec
    rec = nil
    syncMotion()
    settle()
    draw()
    local td = r and r.tmpDir or tmpDir
    local op = r and r.outPath or outPath
    local attr = hs.fs.attributes(td .. "/raw.mov")
    if attr and (attr.size or 0) > 0 then
      runIngest(td, op, voice)
    else
      hs.execute("rm -rf " .. string.format("%q", td))
      notify(T("n_nosave"), T("n_nosave_body"))
    end
  end, args)

  if not task:start() then
    hs.execute("rm -rf " .. string.format("%q", tmpDir))
    notify(T("n_nostart"), T("n_nostart_body"))
    return
  end

  rec = { task = task, tmpDir = tmpDir, outPath = outPath, started = hs.timer.secondsSinceEpoch(), voice = voice }
  syncMotion()
  settle()
  draw()
end

stop = function()
  if not rec or rec.stopping then return end
  rec.stopping = true
  local f = io.open(rec.tmpDir .. "/.stop", "w")
  if f then f:write("stop"); f:close() end
  draw()
end

---------------------------------------------------------------- 会議・面接の音声録音・軽量化・自動コピー
local function flashAudioCopied(path, sizeText)
  if audCopiedFlash and audCopiedFlash.timer then audCopiedFlash.timer:stop() end
  audCopiedFlash = { path = path, sizeText = sizeText }
  audCopiedFlash.timer = hs.timer.doAfter(5.0, function()
    audCopiedFlash = nil
    draw()
    settle()
  end)
  draw()
  settle()
end

local function runAudioIngest(tmpDir, outBase)
  audBusy = audBusy + 1
  syncMotion()
  settle()
  draw()
  local args = { tmpDir, outBase, "--max-mb", tostring(AUDIO_MAX_MB), "--bitrate", tostring(AUDIO_BITRATE) }
  local t = hs.task.new(INGEST_AUDIO, function(code, out, err)
    audBusy = math.max(0, audBusy - 1)
    syncMotion()
    if code == 0 then
      local savedPath, bytes, dur, parts = (out or ""):match("OK\t([^\t\r\n]+)\t(%d+)\t(%d+)\t(%d+)")
      savedPath = savedPath or (outBase .. ".mp3")
      local nParts = tonumber(parts) or 1
      local sizeText = formatBytes(bytes)
      local baseName = savedPath:match("([^/]+)$") or savedPath
      local copied = copyFileToClipboard(savedPath)
      lastAudioCopied = {
        path = savedPath,
        bytes = tonumber(bytes) or 0,
        sizeText = sizeText,
        duration = tonumber(dur) or 0,
        parts = nParts,
        copied = copied,
        at = os.date("%Y-%m-%dT%H:%M:%S"),
      }
      if copied then
        flashAudioCopied(savedPath, sizeText)
        if nParts > 1 then
          notify(T("n_aud_copied_split", sizeText, nParts), T("n_aud_copied_split_body", baseName), savedPath)
        else
          notify(T("n_aud_copied", sizeText), T("n_aud_copied_body", baseName), savedPath)
        end
      else
        draw()
        settle()
        notify(T("n_aud_copy_fail"), T("n_copy_fail_body", savedPath), savedPath)
      end
    else
      draw()
      settle()
      local msg = (err or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 140)
      notify(T("n_aud_prep_fail"), T("n_prep_fail_body", msg ~= "" and msg or outBase))
    end
  end, args)
  if not t:start() then
    audBusy = math.max(0, audBusy - 1)
    syncMotion()
    draw()
    settle()
    notify(T("n_aud_prep_fail"), T("n_prep_fail_body", "ingest-audio.sh"))
  end
end

startAudio = function()
  if rec or aud then return end
  if audCopiedFlash and audCopiedFlash.timer then audCopiedFlash.timer:stop() end
  audCopiedFlash = nil
  local id = os.date("%Y-%m-%d_%H%M%S")
  local tmpRoot = ROOT .. "/.tmp"
  local tmpDir = tmpRoot .. "/" .. id .. "_audio"
  local outBase = ROOT .. "/" .. id .. "_audio"
  hs.fs.mkdir(ROOT); hs.fs.mkdir(tmpRoot); hs.fs.mkdir(tmpDir)

  local args = { tmpDir, "--max-sec", "10800" }
  local task = hs.task.new(AUDIO_RUN, function()
    local a = aud
    aud = nil
    syncMotion()
    settle()
    draw()
    local td = a and a.tmpDir or tmpDir
    local ob = a and a.outBase or outBase
    local sAttr = hs.fs.attributes(td .. "/sys.pcm")
    local mAttr = hs.fs.attributes(td .. "/mic.pcm")
    local hasData = (sAttr and (sAttr.size or 0) >= 9600) or (mAttr and (mAttr.size or 0) >= 9600)
    if hasData then
      runAudioIngest(td, ob)
    else
      hs.execute("rm -rf " .. string.format("%q", td))
      notify(T("n_aud_nosave"), T("n_aud_nosave_body"))
    end
  end, args)

  if not task:start() then
    hs.execute("rm -rf " .. string.format("%q", tmpDir))
    notify(T("n_aud_nostart"), T("n_aud_nostart_body"))
    return
  end

  aud = { task = task, tmpDir = tmpDir, outBase = outBase, started = hs.timer.secondsSinceEpoch() }
  syncMotion()
  settle()
  draw()
end

stopAudio = function()
  if not aud or aud.stopping then return end
  aud.stopping = true
  local f = io.open(aud.tmpDir .. "/.stop", "w")
  if f then f:write("stop"); f:close() end
  draw()
end

function M.toggle(voice)
  if rec then
    stop()
  elseif aud then
    notify(T("n_busy_other"), T("n_busy_other_body"))
  else
    if voice == nil then voice = DEFAULT_VOICE end
    start(voice)
  end
end

function M.toggleAudio()
  if aud then
    stopAudio()
  elseif rec then
    notify(T("n_busy_other"), T("n_busy_other_body"))
  else
    startAudio()
  end
end

hs.hotkey.bind({ "ctrl", "alt", "cmd" }, "R", function() M.toggle(DEFAULT_VOICE) end)
hs.hotkey.bind({ "ctrl", "alt", "cmd" }, "A", function() M.toggleAudio() end)
hs.urlevent.bind("rec-toggle", function(_, params)
  local v = DEFAULT_VOICE
  if params and params.voice == "1" then v = true elseif params and params.voice == "0" then v = false end
  M.toggle(v)
end)
hs.urlevent.bind("audio-toggle", function() M.toggleAudio() end)
hs.urlevent.bind("rec-folder", function() openFolder() end)

draw()
notch:show()

M.notch, M.tip, M.motion, M.screenWatch, M.edgeWatch = notch, tip, motion, screenWatch, edgeWatch
M.copyFile = copyFileToClipboard
M.openFolder = openFolder
M.state = function()
  return {
    recording = rec ~= nil,
    stopping = rec and rec.stopping or false,
    busy = busy,
    audioRecording = aud ~= nil,
    audioStopping = aud and aud.stopping or false,
    audioBusy = audBusy,
    width = width,
    side = side,
    yfrac = yfrac,
    mode = mode,
    maxMb = MAX_MB,
    audioMaxMb = AUDIO_MAX_MB,
    audioBitrate = AUDIO_BITRATE,
    defaultVoice = DEFAULT_VOICE,
    lastCopied = lastCopied,
    lastAudioCopied = lastAudioCopied,
  }
end
M.testDrop = function(x, y) mode = "floating"; float.x, float.y = x, y; float.vx, float.vy = 0, 0; float.sx, float.sy = 1, 1; draw(); snap() end
return M

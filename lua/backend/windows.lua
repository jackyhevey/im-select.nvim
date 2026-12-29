-- Windows 输入法 API（LuaJIT FFI）
-- 成功返回结果，失败返回 nil, 错误信息
local ffi = require("ffi")

-- 逐条声明，某一条与其他插件冲突时不影响其余声明
for _, decl in ipairs({
    "void* GetForegroundWindow(void);",
    "unsigned long GetWindowThreadProcessId(void* hWnd, unsigned long* pid);",
    "void* GetKeyboardLayout(unsigned long idThread);",
    "int GetKeyboardLayoutNameA(char* pwszKLID);",
    "void* LoadKeyboardLayoutA(const char* pwszKLID, unsigned int Flags);",
    "int GetKeyboardLayoutList(int nBuff, void** lpList);",
    "int PostMessageA(void* hWnd, unsigned int Msg, uintptr_t wParam, intptr_t lParam);",
    "intptr_t SendMessageTimeoutA(void* hWnd, unsigned int Msg, uintptr_t wParam, intptr_t lParam, unsigned int fuFlags, unsigned int uTimeout, uintptr_t* lpdwResult);",
    "void* ImmGetDefaultIMEWnd(void* hWnd);",
}) do
    pcall(ffi.cdef, decl)
end

local user32 = ffi.load("user32")
local imm32 = ffi.load("imm32")

local KLF_ACTIVATE = 0x0001
local WM_INPUTLANGCHANGEREQUEST = 0x0050
local WM_IME_CONTROL = 0x0283
local IMC_GETOPENSTATUS = 0x0005
local IMC_SETOPENSTATUS = 0x0006
local SMTO_ABORTIFHUNG = 0x0002

local M = {}

local function foreground_window()
    local hwnd = user32.GetForegroundWindow()
    if hwnd == nil then
        return nil, "GetForegroundWindow failed"
    end
    return hwnd
end

local function hkl_to_klid(hkl)
    local val = tonumber(ffi.cast("uint32_t", ffi.cast("uintptr_t", hkl)))
    local lo = val % 0x10000
    local hi = math.floor(val / 0x10000)
    return string.format("%08X", hi == lo and lo or val)
end

local function ime_control(command, value)
    local hwnd, err = foreground_window()
    if not hwnd then
        return nil, err
    end
    local ime = imm32.ImmGetDefaultIMEWnd(hwnd)
    if ime == nil then
        return nil, "ImmGetDefaultIMEWnd failed"
    end

    local result = ffi.new("uintptr_t[1]")
    local ok = user32.SendMessageTimeoutA(ime, WM_IME_CONTROL, command, value, SMTO_ABORTIFHUNG, 100, result)
    if ok == 0 then
        return nil, "SendMessageTimeoutA failed"
    end
    return tonumber(result[0])
end

-- 返回前台窗口的键盘布局，如 "00000409"
function M.get_input_method()
    local hwnd, err = foreground_window()
    if not hwnd then
        return nil, err
    end
    local hkl = user32.GetKeyboardLayout(user32.GetWindowThreadProcessId(hwnd, nil))
    if hkl ~= nil then
        return hkl_to_klid(hkl)
    end

    -- 传统控制台窗口可能取不到，退回到当前线程的布局
    local buf = ffi.new("char[9]")
    if user32.GetKeyboardLayoutNameA(buf) == 0 then
        return nil, "GetKeyboardLayoutNameA failed"
    end
    return ffi.string(buf)
end

function M.set_input_method(klid)
    local hkl = user32.LoadKeyboardLayoutA(klid, KLF_ACTIVATE)
    if hkl == nil then
        return nil, "input method not found: " .. klid
    end
    local hwnd, err = foreground_window()
    if not hwnd then
        return nil, err
    end
    local ok = user32.PostMessageA(hwnd, WM_INPUTLANGCHANGEREQUEST, 0, ffi.cast("intptr_t", hkl))
    if ok == 0 then
        return nil, "PostMessageA failed"
    end
    return true
end

function M.list_input_methods()
    local count = user32.GetKeyboardLayoutList(0, nil)
    if count == 0 then
        return {}
    end
    local hkls = ffi.new("void*[?]", count)
    count = user32.GetKeyboardLayoutList(count, hkls)

    local klids = {}
    for i = 0, count - 1 do
        klids[#klids + 1] = hkl_to_klid(hkls[i])
    end
    return klids
end

function M.get_ime_state()
    local status, err = ime_control(IMC_GETOPENSTATUS, 0)
    if not status then
        return nil, err
    end
    return status ~= 0
end

function M.set_ime_state(enabled)
    local status, err = ime_control(IMC_SETOPENSTATUS, enabled and 1 or 0)
    if not status then
        return nil, err
    end
    return true
end

return M

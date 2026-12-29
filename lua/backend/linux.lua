-- Linux 后端：用 LuaJIT FFI 调 libdbus，直接和 fcitx5 通信（仅支持 fcitx5）
local ffi = require("ffi")

ffi.cdef([[
  typedef struct DBusConnection DBusConnection;
  typedef struct DBusMessage DBusMessage;
  typedef struct {
    const char *name;
    const char *message;
    unsigned int dummy;
    void *padding;
  } DBusError;

  void dbus_error_init(DBusError *error);
  void dbus_error_free(DBusError *error);
  DBusConnection *dbus_bus_get(int type, DBusError *error);
  void dbus_connection_set_exit_on_disconnect(DBusConnection *c, unsigned int exit);
  DBusMessage *dbus_message_new_method_call(const char *dest, const char *path,
                                            const char *iface, const char *method);
  unsigned int dbus_message_append_args(DBusMessage *m, int first_type, ...);
  unsigned int dbus_message_get_args(DBusMessage *m, DBusError *error, int first_type, ...);
  DBusMessage *dbus_connection_send_with_reply_and_block(DBusConnection *c, DBusMessage *m,
                                                         int timeout_ms, DBusError *error);
  void dbus_message_unref(DBusMessage *m);
]])

-- 加载失败时这里会抛错，由主模块回退到 fcitx5-remote
local dbus = ffi.load("libdbus-1.so.3")

local SESSION_BUS = 0
local TYPE_STRING = string.byte("s")
local END = ffi.new("int", 0) -- 可变参数必须显式传 int
local TIMEOUT_MS = 100

local err = ffi.new("DBusError")
dbus.dbus_error_init(err)
local conn

local M = {}

local function take_error()
    local msg = err.message ~= nil and ffi.string(err.message) or "D-Bus 调用失败"
    dbus.dbus_error_free(err)
    return msg
end

local function call(method, arg)
    if not conn then
        local c = dbus.dbus_bus_get(SESSION_BUS, err)
        if c == nil then
            return nil, take_error()
        end
        -- 默认总线断开时会直接结束进程，必须关掉
        dbus.dbus_connection_set_exit_on_disconnect(c, 0)
        conn = c
    end

    local msg =
        dbus.dbus_message_new_method_call("org.fcitx.Fcitx5", "/controller", "org.fcitx.Fcitx.Controller1", method)
    if msg == nil then
        return nil, "创建 D-Bus 消息失败"
    end
    if arg then
        local value = ffi.new("const char*[1]", { arg })
        if dbus.dbus_message_append_args(msg, TYPE_STRING, value, END) == 0 then
            dbus.dbus_message_unref(msg)
            return nil, "添加 D-Bus 参数失败"
        end
    end

    local reply = dbus.dbus_connection_send_with_reply_and_block(conn, msg, TIMEOUT_MS, err)
    dbus.dbus_message_unref(msg)
    if reply == nil then
        return nil, take_error()
    end
    return reply
end

function M.get()
    local reply, e = call("CurrentInputMethod")
    if not reply then
        return nil, e
    end
    local out = ffi.new("const char*[1]")
    local name
    if dbus.dbus_message_get_args(reply, err, TYPE_STRING, out, END) ~= 0 then
        name = ffi.string(out[0]) -- 要在 unref 之前复制
    else
        e = take_error()
    end
    dbus.dbus_message_unref(reply)
    return name, e
end

--- 切换输入法，name 是 fcitx5 的内部名称，如 keyboard-us、pinyin、rime
function M.switch(name)
    if type(name) ~= "string" then
        return nil, "输入法名称必须是字符串"
    end
    local reply, e = call("SetCurrentIM", name)
    if not reply then
        return nil, e
    end
    dbus.dbus_message_unref(reply)

    -- 名称无效时 fcitx5 不报错，所以读回来确认
    local current, get_err = M.get()
    if not current then
        return nil, get_err
    end
    if current ~= name then
        return nil, ("没有切换到 %s，当前是 %s"):format(name, current)
    end
    return true
end

return M

-- Sandbox（沙箱 / ext_overlay）管理页
--
-- 机制在 24.10 完整保留：
--   /usr/sbin/sandbox {status,commit,reset,exit}
--   /usr/sbin/mount_root 的 prepare_ext_overlay() 在开机时处理 .commit/.reset
-- 缺的只是 LuCI 入口，本控制器补上。
--
-- 语义（与 21.02 一致）：
--   启用：把某个数据分区在 fstab 里的 target 改成 /overlay 并启用，重启后
--         overlay 的 upper 落到该分区（/ext_overlay），不写 eMMC。
--   提交：下次开机把沙箱里累积的改动合并回主 overlay。
--   重置：下次开机丢弃沙箱内容。
--   退出：关闭 /overlay 挂载，回到内置 overlay。

module("luci.controller.sandbox", package.seeall)

local sys = require "luci.sys"
local fs = require "nixio.fs"
local uci = require "luci.model.uci"

function index()
    entry({"admin", "system", "sandbox"}, call("action_view"), _("Sandbox"), 60).leaf = true
end

local function in_sandbox()
    return sys.call("grep -q 'upperdir=/ext_overlay/upper' /proc/mounts") == 0
end

-- 读取 /proc/mounts，列出可用于沙箱的本地数据盘
local function list_disks()
    local out = {}
    local f = io.open("/proc/mounts", "r")
    if not f then return out end
    for line in f:lines() do
        local dev, mp, fstype = line:match("^(%S+)%s+(%S+)%s+(%S+)")
        if dev and mp and fstype then
            if mp:match("^/mnt/") and (fstype == "ext4" or fstype == "xfs" or fstype == "btrfs" or fstype == "f2fs") then
                local uuid = sys.exec(string.format("blkid -s UUID -o value %q 2>/dev/null", dev))
                uuid = uuid and uuid:gsub("%s+$", "") or ""
                out[#out + 1] = { dev = dev, mp = mp, fstype = fstype, uuid = uuid }
            end
        end
    end
    f:close()
    return out
end

function action_view()
    -- 24.10 的 ucode 路由不会把 POST 派发到 Lua 控制器的 post() 子节点
    -- （实测 POST /admin/system/sandbox/action 只会得到本视图，动作不执行），
    -- 因此动作直接挂在叶子节点上，按请求方法分发。
    if (luci.http.getenv("REQUEST_METHOD") or "") == "POST" then
        return action_do()
    end
    luci.template.render("sandbox/status", {
        in_sandbox = in_sandbox(),
        disks = list_disks()
    })
end

-- 动作函数由 ucode bridge 调用，执行期没有模板全局 `_`（实测会 500：
-- "attempt to call global '_' (a nil value)"），这里自带一个兜底。
local function tr(s)
    return (type(_) == "function") and _(s) or s
end

function action_do()
    local action = luci.http.formvalue("action") or ""
    local mp = luci.http.formvalue("mp") or ""
    local msg, err

    if action == "enable" then
        -- 找到该挂载点的设备与 UUID
        local dev, uuid
        local f = io.open("/proc/mounts", "r")
        if f then
            for line in f:lines() do
                local d, m = line:match("^(%S+)%s+(%S+)")
                if m == mp then dev = d end
            end
            f:close()
        end
        if dev then
            uuid = sys.exec(string.format("blkid -s UUID -o value %q 2>/dev/null", dev))
            uuid = uuid and uuid:gsub("%s+$", "") or ""
        end

        if not uuid or uuid == "" then
            err = tr("Cannot determine the UUID of the selected disk.")
        else
            local c = uci.cursor()
            -- 1) 关掉同一个 uuid 的普通挂载，避免开机重复挂载
            c:foreach("fstab", "mount", function(s)
                if s.uuid == uuid and s.target ~= "/overlay" then
                    c:set("fstab", s[".name"], "enabled", "0")
                end
            end)
            -- 2) 找到/新建 target=/overlay 的挂载段
            local found = nil
            c:foreach("fstab", "mount", function(s)
                if s.target == "/overlay" then found = s[".name"] end
            end)
            if found then
                c:set("fstab", found, "uuid", uuid)
                c:set("fstab", found, "enabled", "1")
            else
                c:add("fstab", "mount")
                c:set("fstab", "@mount[-1]", "target", "/overlay")
                c:set("fstab", "@mount[-1]", "uuid", uuid)
                c:set("fstab", "@mount[-1]", "enabled", "1")
            end
            c:commit("fstab")
            msg = tr("Sandbox enabled. Reboot to take effect.")
        end

    elseif action == "commit" or action == "reset" or action == "exit" then
        local rc = sys.call(string.format("/usr/sbin/sandbox %s >/dev/null 2>&1", action))
        if rc == 0 then
            msg = tr("Action queued. Reboot to take effect.")
        else
            err = tr("Action failed (not in sandbox?).")
        end
    else
        err = tr("Unknown action.")
    end

    luci.template.render("sandbox/status", {
        in_sandbox = in_sandbox(),
        disks = list_disks(),
        msg = msg,
        err = err
    })
end

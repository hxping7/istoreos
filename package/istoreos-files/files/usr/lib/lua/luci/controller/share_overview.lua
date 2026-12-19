-- D3: 统一共享总览（Samba / WebDAV / NFS）
--
-- 背景：21.02.3 有 unishare 统一共享页；24.10 没有 unishare，共享能力拆成
--   samba4（LuCI: luci-app-samba4） + gowebdav（商店 luci-app-gowebdav） + nfs。
--   本控制器只做"只读聚合 + 跳转"，不复制各应用的配置逻辑，避免双写冲突。
--
-- 依赖：luci-lua-runtime（镜像已 =y）、luci-base。
-- 设计原则：任何一项服务缺失/未装都不能让页面 500，全部走防御式读取。

module("luci.controller.share_overview", package.seeall)

local sys = require "luci.sys"
local uci = require "luci.model.uci"

function index()
    entry({"admin", "nas", "share_overview"},
          call("action_overview"), _("Share Overview"), 5).leaf = true
end

local function running(cmd)
    return sys.call(cmd .. " >/dev/null 2>&1") == 0
end

local function uget(c, cfg, sect, opt)
    local ok, v = pcall(function() return c:get(cfg, sect, opt) end)
    if ok then return v end
    return nil
end

local function collect_samba(c)
    local d = {
        installed = true,
        running = running("/etc/init.d/samba4 running"),
        enabled = running("/etc/init.d/samba4 enabled"),
        workgroup = uget(c, "samba4", "samba", "workgroup") or "-",
        description = uget(c, "samba4", "samba", "description") or "-",
        shares = {}
    }
    pcall(function()
        c:foreach("samba4", "sambashare", function(s)
            d.shares[#d.shares + 1] = {
                name = s.name or "-",
                path = s.path or "-",
                read_only = (s.read_only == "1"),
                browseable = (s.browseable ~= "0")
            }
        end)
    end)
    return d
end

local function collect_gowebdav(c)
    local d = {
        installed = false,
        running = false,
        enabled = false,
        port = "6086",
        root = "/mnt",
        user = "",
        read_only = false,
        allow_wan = false,
        https = false
    }
    -- 用 foreach 而不是 get(cfg, section)：前者在本镜像的 ubus-uci 链路上
    -- 已被 Samba 分支验证可用，且能一次性拿到整段配置。
    pcall(function()
        c:foreach("gowebdav", "gowebdav", function(s)
            d.installed = true
            d.enabled   = (s.enable == "1")
            d.port      = s.listen_port or d.port
            d.root      = s.root_dir or d.root
            d.user      = s.username or ""
            d.read_only = (s.read_only == "1")
            d.allow_wan = (s.allow_wan == "1")
            d.https     = (s.use_https == "1")
            return false   -- 单实例配置，取第一个即可
        end)
    end)
    -- 只认官方单实例对应的端口（UniShare 也会跑 gowebdav 多实例，不能用 pgrep gowebdav）
    d.running = (sys.call(string.format(
        "pgrep -f 'gowebdav .*-http :%s( |$)' >/dev/null 2>&1", d.port)) == 0)
    return d
end

local function collect_nfs(c)
    local d = {
        -- 24.10: nfs-kernel-server 提供 /usr/sbin/rpc.nfsd；配置在 /etc/config/nfs
        -- （旧实现误判 nfsd.nfsd，导致装了 NFS 也显示未安装）
        installed = (sys.call("test -x /usr/sbin/rpc.nfsd >/dev/null 2>&1") == 0),
        enabled = false,
        exports = {}
    }
    pcall(function()
        c:foreach("nfs", "share", function(s)
            if s.enabled == "1" then d.enabled = true end
        end)
    end)
    local f = io.open("/etc/exports", "r")
    if f then
        for line in f:lines() do
            line = line:gsub("^%s+", ""):gsub("%s+$", "")
            if line ~= "" and line:sub(1, 1) ~= "#" then
                d.exports[#d.exports + 1] = line
            end
        end
        f:close()
    end
    return d
end

function action_overview()
    local c = uci.cursor()
    luci.template.render("share_overview/overview", {
        samba = collect_samba(c),
        webdav = collect_gowebdav(c),
        nfs = collect_nfs(c)
    })
end

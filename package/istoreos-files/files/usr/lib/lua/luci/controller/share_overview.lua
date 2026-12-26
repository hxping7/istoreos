-- 共享总览（Samba / WebDAV / FTP / NFS）
--
-- 数据源：/etc/config/netshare（唯一）+ 少量 pgrep 探活；NFS 部分保留原样（读 nfsd）。
-- 本控制器只做只读聚合 + 跳转，任何一项缺失都不能让页面 500，全部走防御式读取。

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

-- UCI 里的 list 字段经 cursor 读出来可能是 table（数组）或字符串，统一成数组
local function to_list(v)
    local out = {}
    local function add(x)
        if type(x) == "table" then
            for _, y in ipairs(x) do add(y) end
        elseif type(x) == "string" then
            for w in x:gmatch("[^%s,]+") do out[#out + 1] = w end
        end
    end
    add(v)
    return out
end

-- rw / ro 名单（rw 优先；rw、ro 都出现的用户算 rw）
local function split_roles(sh)
    local rwset, roset, rw, ro = {}, {}, {}, {}
    for _, u in ipairs(to_list(sh.rw_users)) do
        if not rwset[u] then rwset[u] = true; rw[#rw + 1] = u end
    end
    for _, u in ipairs(to_list(sh.ro_users)) do
        if not rwset[u] and not roset[u] then roset[u] = true; ro[#ro + 1] = u end
    end
    return rw, ro, rwset, roset
end

local function collect_netshare(c)
    local d = {
        enabled = true,
        workgroup = "WORKGROUP",
        description = "Xiaobao NAS",
        ftp_port = "21",
        ftps = false,
        smb_running = false,
        ftp_running = false,
        samba = {},
        webdav = {},
        ftp = {},
        has_shares = false,
        has_users = false,
    }

    pcall(function()
        c:foreach("netshare", "netshare", function(s)
            if s.enabled ~= nil then d.enabled = (s.enabled == "1") end
            d.workgroup = s.workgroup or d.workgroup
            d.description = s.description or d.description
            d.ftp_port = s.ftp_port or d.ftp_port
            d.ftps = (s.ftps == "1")
        end)
    end)

    pcall(function()
        c:foreach("netshare", "user", function(s)
            d.has_users = true
        end)
    end)

    local webdav = {}
    pcall(function()
        c:foreach("netshare", "share", function(s)
            d.has_shares = true
            local name = s.name or "-"
            local path = s.path or "-"
            local active = d.enabled and (s.enabled ~= "0")
            local rw, ro, rwset, roset = split_roles(s)

            if active and s.samba == "1" then
                d.samba[#d.samba + 1] = {
                    name = name,
                    path = path,
                    rw = rw,
                    ro = ro,
                    browseable = (s.browseable ~= "0"),
                }
            end

            if active and s.webdav == "1" and type(s.webdav_ports) == "string" then
                for pair in s.webdav_ports:gmatch("%S+") do
                    local u, port = pair:match("^([^=]+)=(%d+)$")
                    if u and port then
                        local is_ro = (not rwset[u]) and roset[u] == true
                        local up = running(string.format("pgrep -f 'gowebdav .*-http :%s( |$)'", port))
                        webdav[#webdav + 1] = {
                            share = name,
                            user = u,
                            port = port,
                            readonly = is_ro,
                            running = up,
                        }
                    end
                end
            end

            if active and s.ftp == "1" then
                d.ftp[#d.ftp + 1] = { name = name, rw = rw, ro = ro }
            end
        end)
    end)
    d.webdav = webdav

    d.smb_running = running("pgrep -f '/usr/sbin/smbd|smbd -F'")
    d.ftp_running = running("pgrep -f '/usr/sbin/vsftpd'")

    return d
end

local function collect_nfs(c)
    local d = {
        -- 24.10: nfs-kernel-server 提供 /usr/sbin/rpc.nfsd；配置在 /etc/config/nfs
        installed = (sys.call("test -x /usr/sbin/rpc.nfsd >/dev/null 2>&1") == 0),
        enabled = false,
        exports = {},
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
        netshare = collect_netshare(c),
        nfs = collect_nfs(c),
    })
end
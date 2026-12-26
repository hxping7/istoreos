-- 网络共享（netshare）：Samba / WebDAV / FTP 统一管理页面 + 目录选择器 JSON 动作
--
-- 数据源：/etc/config/netshare（唯一）
-- 路由：admin/nas/netshare（CBI 页），admin/nas/netshare/browse（目录浏览 JSON）

module("luci.controller.netshare", package.seeall)

local http = require "luci.http"
local sys = require "luci.sys"
local util = require "luci.util"
local nfs = require "nixio.fs"
local i18n = require "luci.i18n"
local uci = require "luci.model.uci"

function index()
	local page = entry({"admin", "nas", "netshare"}, cbi("netshare"), _("Network Share"), 7)
	page.dependent = false
	entry({"admin", "nas", "netshare", "browse"}, call("action_browse")).leaf = true
end

-- 归一路径并做安全校验：只允许 /mnt 或其子路径，拒绝 .. 与 NUL
local function ns_normalize_path(p)
	if type(p) ~= "string" then return nil end
	if p == "" then p = "/mnt" end
	if p:find("%.%.") then return nil end
	if p:find("%z") then return nil end
	p = p:gsub("/+", "/")
	if #p > 1 then p = p:gsub("/+$", "") end
	if p == "/mnt" then return p end
	if not p:match("^/mnt/.+") then return nil end
	return p
end

local function ns_read_mounts()
	local mounts = {}
	local f = io.open("/proc/mounts", "r")
	if not f then return mounts end
	for line in f:lines() do
		local dev, mp, fstype, opts = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
		if mp then
			mp = mp:gsub("\\040", " ")
			mounts[mp] = { dev = dev, fstype = fstype, opts = opts or "" }
		end
	end
	f:close()
	return mounts
end

local function ns_mount_of(mounts, path)
	local best, info = nil, nil
	for mp, m in pairs(mounts) do
		if path == mp or path:sub(1, #mp + 1) == mp .. "/" then
			if not best or #mp > #best then
				best, info = mp, m
			end
		end
	end
	return best, info
end

local function ns_is_ro(m)
	if not m then return false end
	local opts = "," .. m.opts .. ","
	return opts:find(",ro,", 1, true) ~= nil
end

local function ns_list_dirs(path)
	local out = {}
	local ok, iter = pcall(nfs.dir, path)
	if not ok or not iter then return out end
	for name in iter do
		if type(name) == "string" and not name:match("^%.") then
			local full = path .. "/" .. name
			local ty = nfs.stat(full, "type")
			if ty == "dir" or ty == "directory" then
				out[#out + 1] = full
			end
		end
	end
	return out
end

local function ns_send_json(tbl)
	http.prepare_content("application/json")
	if type(http.write_json) == "function" then
		http.write_json(tbl)
	else
		http.write(util.serialize_json(tbl))
	end
end

-- GET /cgi-bin/luci/admin/nas/netshare/browse?path=<绝对路径>
function action_browse()
	local path = ns_normalize_path(http.formvalue("path"))
	local result

	if not path then
		result = { ok = false, error = "invalid path", path = "", parent = "", dirs = {} }
	else
		local ty = nfs.stat(path, "type")
		if ty ~= "dir" and ty ~= "directory" then
			result = { ok = false, error = "not a directory", path = path, parent = "", dirs = {} }
		else
			local mounts = ns_read_mounts()
			local dirs = {}
			for _, full in ipairs(ns_list_dirs(path)) do
				local name = full:match("([^/]+)$") or full
				local _, m = ns_mount_of(mounts, full)
				local ro = ns_is_ro(m)
				local writable = 0
				if not ro then
					local ok, acc = pcall(nfs.access, full, "w")
					if ok and acc then writable = 1 end
				end
				dirs[#dirs + 1] = {
					name = name,
					path = full,
					readonly = ro and 1 or 0,
					writable = writable,
					mounted = (mounts[full] ~= nil) and 1 or 0,
				}
			end
			table.sort(dirs, function(a, b) return a.name < b.name end)

			local parent = ""
			if path ~= "/mnt" then
				parent = path:match("^(.*)/[^/]+$") or "/mnt"
				if parent ~= "/mnt" and not parent:match("^/mnt/") then parent = "/mnt" end
			end
			result = { ok = true, path = path, parent = parent, dirs = dirs }
		end
	end

	ns_send_json(result)
end
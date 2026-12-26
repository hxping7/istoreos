-- 网络共享（netshare）：Samba / WebDAV / FTP 统一配置页面（luci.cbi 老风格）
--
-- 数据源：/etc/config/netshare（唯一）。保存后调用 /etc/init.d/netshare reload，
-- 由 init 生成 smb.conf / vsftpd.conf / bind 挂载 / procd 实例。
-- 目录选择器：path 字段用 view/netshare/pathpicker.htm + picker.htm（弹窗列目录，
-- 数据来自 controller/netshare.lua 的 browse JSON 动作）。

local uci = require "luci.model.uci"
local fs = require "nixio.fs"
local sys = require "luci.sys"
local http = require "luci.http"
local xml = require "luci.xml"

local m, s, o

local function list_values(v)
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

local function valid_user_name(v)
	if type(v) ~= "string" or #v < 1 or #v > 32 then return false end
	if v == "root" or v == "nobody" then return false end
	return v:match("^[A-Za-z_][A-Za-z0-9_%-]*$") ~= nil
end

local function valid_share_name(v)
	if type(v) ~= "string" or #v < 1 or #v > 32 then return false end
	return v:match("^[A-Za-z0-9][A-Za-z0-9%.%-_]*$") ~= nil
end

-- 已定义用户 -> 是否有非空密码
local function defined_users()
	local res = {}
	local c = uci.cursor()
	c:foreach("netshare", "user", function(sct)
		if sct.name and sct.name ~= "" then
			res[sct.name] = (sct.password ~= nil and sct.password ~= "")
		end
	end)
	return res
end

-- 读取只读状态块数据（不含密码）
local function collect_status()
	local c = uci.cursor()
	local st = {
		enabled = true,
		smb_running = false,
		ftp_running = false,
		ftp_port = "21",
		ftps = false,
		webdav = {},
	}
	local en = c:get("netshare", "main", "enabled")
	st.enabled = (en == nil) or (en == "1")
	st.ftp_port = c:get("netshare", "main", "ftp_port") or "21"
	st.ftps = (c:get("netshare", "main", "ftps") == "1")
	st.smb_running = (sys.call("pgrep -f '/usr/sbin/smbd|smbd -F' >/dev/null 2>&1") == 0)
	st.ftp_running = (sys.call("pgrep -f '/usr/sbin/vsftpd' >/dev/null 2>&1") == 0)

	pcall(function()
		c:foreach("netshare", "share", function(sh)
			local name = sh.name or ""
			local share_en = (sh.enabled ~= "0") and st.enabled
			if not share_en or sh.webdav ~= "1" or type(sh.webdav_ports) ~= "string" then
				return
			end
			local rw, ro, rwset, roset = {}, {}, {}, {}
			for _, u in ipairs(list_values(sh.rw_users)) do
				rw[#rw + 1] = u
				rwset[u] = true
			end
			for _, u in ipairs(list_values(sh.ro_users)) do
				ro[#ro + 1] = u
				roset[u] = true
			end
			for pair in sh.webdav_ports:gmatch("%S+") do
				local u, port = pair:match("^([^=]+)=(%d+)$")
				if u and port then
					local is_ro = (not rwset[u]) and roset[u] == true
					local running = (sys.call("pgrep -f 'gowebdav .*-http :" .. port .. "( |$)' >/dev/null 2>&1") == 0)
					st.webdav[#st.webdav + 1] = {
						share = name,
						user = u,
						port = port,
						readonly = is_ro,
						running = running,
					}
				end
			end
		end)
	end)

	return st
end

local function user_name_taken(name, self_section)
	local taken = false
	m.uci:foreach("netshare", "user", function(sct)
		if sct[".name"] ~= self_section and sct.name == name then
			taken = true
		end
	end)
	return taken
end

local function share_name_taken(name, self_section)
	local taken = false
	m.uci:foreach("netshare", "share", function(sct)
		if sct[".name"] ~= self_section and sct.name == name then
			taken = true
		end
	end)
	return taken
end

-- 读取当前表单里某个 share 字段的提交值（用于跨字段校验）
local function posted_list(section, opt)
	local v = http.formvalue("cbid.netshare." .. tostring(section) .. "." .. opt)
	return list_values(v)
end

m = Map("netshare", translate("Network Share"),
	translate("One entry manages Samba, WebDAV and FTP for a shared directory. " ..
		"Users, shares and protocol switches are stored in /etc/config/netshare."))

-- ------------------------- 只读状态块 -------------------------
s = m:section(SimpleSection)
s.template = "netshare/status"
s.status = collect_status()

-- ------------------------- 全局设置 -------------------------
s = m:section(NamedSection, "main", "netshare", translate("General Settings"))

o = s:option(Flag, "enabled", translate("Enable Network Share"))
o.default = "1"
o.rmempty = false

o = s:option(Value, "workgroup", translate("Workgroup"))
o.default = "WORKGROUP"
o.rmempty = false
o.placeholder = "WORKGROUP"

o = s:option(Value, "description", translate("Description"))
o.default = "Xiaobao NAS"
o.rmempty = false
o.placeholder = "Xiaobao NAS"

o = s:option(Value, "ftp_port", translate("FTP Port"))
o.default = "21"
o.rmempty = false
o.placeholder = "21"
o.validate = function(self, value, section)
	if not value or not value:match("^%d+$") then
		return nil, translate("FTP port must be 21 or 1024-65535.")
	end
	local n = tonumber(value)
	if not n or (n ~= 21 and (n < 1024 or n > 65535)) then
		return nil, translate("FTP port must be 21 or 1024-65535.")
	end
	return tostring(n)
end

o = s:option(Flag, "ftps", translate("Enable TLS (FTPS) for FTP"))
o.default = "0"
o.rmempty = false
o.description = translate("Off by default: plain FTP only. When enabled a self-signed certificate is generated and explicit FTPS is available on the same port.")

o = s:option(Value, "webdav_base_port", translate("WebDAV Base Port"))
o.default = "6086"
o.rmempty = false
o.placeholder = "6086"
o.description = translate("Lower bound for WebDAV ports; each user instance gets its own port from here.")
o.validate = function(self, value, section)
	local n = tonumber(value)
	if not n or not value:match("^%d+$") or n < 1024 or n > 65535 then
		return nil, translate("WebDAV base port must be 1024-65535.")
	end
	return tostring(n)
end

-- ------------------------- 用户管理 -------------------------
local users = m:section(TypedSection, "user", translate("Users"),
	translate("Accounts shared by Samba, WebDAV and FTP. An empty password disables login for all protocols."))
users.anonymous = true
users.addremove = true
users.template = "cbi/tblsection"
users.template_addremove = "netshare/adduser"

o = users:option(Value, "name", translate("Username"))
o.rmempty = false
o.placeholder = "hxp"
o.validate = function(self, value, section)
	if not valid_user_name(value) then
		return nil, translate("Username must match A-Z a-z 0-9 _ - (start with a letter or _), max 32 characters; root and nobody are reserved.")
	end
	if user_name_taken(value, section) then
		return nil, translate("Username already exists.")
	end
	return value
end

o = users:option(Value, "password", translate("Password"))
o.password = true
o.rmempty = false
o.placeholder = translate("Leave empty to keep unchanged")
o.description = translate("Stored in plain text. Empty password disables login for all protocols.")
-- 不回显已存密码；留空提交时不改动（未提交新值则 CBI 不会写）
o.cfgvalue = function(self, section)
	return ""
end

-- ------------------------- 共享条目 -------------------------
local shares = m:section(TypedSection, "share", translate("Shares"),
	translate("Each entry shares one directory via Samba, WebDAV and/or FTP. " ..
		"WebDAV runs one instance per user with its own port."))
shares.anonymous = true
shares.addremove = true
shares.template = "cbi/tblsection"
shares.template_addremove = "netshare/addshare"

o = shares:option(Flag, "enabled", translate("Enabled"))
o.default = "1"
o.rmempty = false

o = shares:option(Value, "name", translate("Name"))
o.rmempty = false
o.placeholder = "120g"
o.validate = function(self, value, section)
	if not valid_share_name(value) then
		return nil, translate("Share name must be 1-32 characters of A-Z a-z 0-9 . _ - and must not start with - or .")
	end
	if share_name_taken(value, section) then
		return nil, translate("Share name already exists.")
	end
	return value
end

o = shares:option(Value, "path", translate("Directory"))
o.rmempty = false
o.placeholder = "/mnt/sata1-1"
o.template = "netshare/pathpicker"
o.validate = function(self, value, section)
	if type(value) ~= "string" or not value:match("^/mnt/") or value:find("%.%.") then
		return nil, translate("Directory must be an existing directory under /mnt/.")
	end
	local ty = fs.stat(value, "type")
	if ty ~= "dir" and ty ~= "directory" then
		return nil, translate("Directory must be an existing directory under /mnt/.")
	end
	return value
end

o = shares:option(Flag, "samba", "Samba")
o.default = "0"
o.rmempty = false

o = shares:option(Flag, "webdav", "WebDAV")
o.default = "0"
o.rmempty = false
o.validate = function(self, value, section)
	if value == "1" then
		local known = defined_users()
		local total = 0
		for _, u in ipairs(posted_list(section, "rw_users")) do
			if known[u] then total = total + 1 end
		end
		for _, u in ipairs(posted_list(section, "ro_users")) do
			if known[u] then total = total + 1 end
		end
		if total == 0 then
			return nil, translate("WebDAV requires at least one selected user with a non-empty password.")
		end
	end
	return value
end

o = shares:option(Flag, "ftp", "FTP")
o.default = "0"
o.rmempty = false

o = shares:option(DynamicList, "rw_users", translate("Read / Write users"))
o.rmempty = true
o.placeholder = "hxp"

o = shares:option(DynamicList, "ro_users", translate("Read-only users"))
o.rmempty = true
o.placeholder = "readonly"

-- 高级项（Samba）
o = shares:option(Flag, "browseable", translate("Browseable"))
o.default = "1"
o.rmempty = false

o = shares:option(Flag, "guest_ok", translate("Guest OK"))
o.default = "0"
o.rmempty = false

o = shares:option(Flag, "force_root", translate("Force root"))
o.default = "1"
o.rmempty = false

o = shares:option(Value, "create_mask", translate("Create mask"))
o.default = "0666"
o.rmempty = false
o.placeholder = "0666"

o = shares:option(Value, "dir_mask", translate("Directory mask"))
o.default = "0777"
o.rmempty = false
o.placeholder = "0777"

-- 校验：rw_users / ro_users 必须是已定义用户
local function validate_user_list(self, value, section)
	local vals = list_values(value)
	if #vals == 0 then
		return value
	end
	local known = defined_users()
	for _, u in ipairs(vals) do
		if known[u] == nil then
			return nil, translate("Unknown user: ") .. u
		end
	end
	return vals
end

shares.fields["rw_users"].validate = validate_user_list
shares.fields["ro_users"].validate = validate_user_list

-- 删除用户时自动从所有 share 的 rw_users / ro_users 移除；提交后统一 reload
m.on_after_commit = function(self)
	local c = uci.cursor()
	local known = {}
	c:foreach("netshare", "user", function(sct)
		if sct.name and sct.name ~= "" then known[sct.name] = true end
	end)
	local dirty = false
	c:foreach("netshare", "share", function(sct)
		local sec = sct[".name"]
		for _, opt in ipairs({"rw_users", "ro_users"}) do
			local cur = sct[opt]
			if cur ~= nil then
				local list = list_values(cur)
				local keep = {}
				for _, u in ipairs(list) do
					if known[u] then keep[#keep + 1] = u end
				end
				if #keep ~= #list then
					dirty = true
					if #keep == 0 then
						c:delete("netshare", sec, opt)
					else
						c:set("netshare", sec, opt, keep)
					end
				end
			end
		end
	end)
	if dirty then
		c:commit("netshare")
	end
	sys.call("/etc/init.d/netshare reload >/dev/null 2>&1")
end

return m
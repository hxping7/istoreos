-- UniShare：多用户 / 多目录 WebDAV 共享（替代 21.02 的 unishare + webdav2）
--
-- 每个 share 段对应一个 gowebdav 实例（独立端口/账号/目录/只读），
-- 由 /etc/init.d/unishare 用 procd 拉起。本页只做 UCI 编辑，不直接操作进程。

local fs = require "nixio.fs"

local m, s, o

m = Map("unishare", translate("UniShare"),
	translate("Multi-user WebDAV shares. Each entry runs its own gowebdav instance " ..
		"with an independent port, account and root directory."))

-- gowebdav 未安装时给出明确提示（避免用户以为是页面坏了）
if not fs.access("/usr/bin/gowebdav") then
	local warn = m:section(SimpleSection)
	local dv = warn:option(DummyValue, "_missing", translate("gowebdav not installed"))
	dv.rawhtml = true
	dv.default = '<span style="color:#c62828;font-weight:bold">' ..
		translate("The gowebdav binary is missing. Install Go-WebDAV from iStore first.") ..
		'</span>'
end

s = m:section(NamedSection, "main", "unishare", translate("Global settings"))
s.addremove = false
s.anonymous = true

o = s:option(Flag, "enabled", translate("Enable UniShare"))
o.rmempty = false
o.default = "1"
o.description = translate("When disabled, no UniShare instance is started.")

local shares = m:section(TypedSection, "share", translate("WebDAV shares"))
shares.addremove = true
shares.anonymous = false
shares.template = "cbi/tblsection"

o = shares:option(Flag, "enabled", translate("Enabled"))
o.default = "1"
o.rmempty = false

o = shares:option(Value, "name", translate("Name"))
o.rmempty = false
o.placeholder = "Media"

o = shares:option(Value, "path", translate("Directory"))
o.rmempty = false
o.placeholder = "/mnt/sata1-1/media"
o.description = translate("Must be an existing directory on a mounted disk.")

o = shares:option(Value, "port", translate("Port"))
o.datatype = "port"
o.default = "6086"
o.rmempty = false

o = shares:option(Value, "username", translate("Username"))
o.placeholder = translate("leave empty for anonymous")

o = shares:option(Value, "password", translate("Password"))
o.password = true

o = shares:option(Flag, "read_only", translate("Read only"))
o.default = "0"
o.rmempty = false

-- 共享增删改后立即重启服务，否则改动要等整机重启才生效
m.on_after_commit = function()
	luci.sys.call("/etc/init.d/unishare restart >/dev/null 2>&1")
end

return m

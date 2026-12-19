-- 家长控制（域名 + 时段）—— 24.10 下 oaf 应用过滤的替代方案
--
-- 说明：24.10 无 kmod-oaf，无法做"按应用识别"的过滤；本页只做域名层拦截，
-- 命中时段内对指定域名返回 0.0.0.0 / ::，由 /usr/sbin/parental-apply 下发。

local m, s, o

m = Map("parental", translate("Parental Control"),
	translate("Domain-based filtering with time schedules. This replaces the removed " ..
		"oaf/appfilter (which required a kernel module unavailable on 24.10)."))

s = m:section(NamedSection, "main", "parental", translate("Global settings"))
s.addremove = false
s.anonymous = true

o = s:option(Flag, "enabled", translate("Enable parental control"))
o.rmempty = false
o.default = "1"

local rules = m:section(TypedSection, "rule", translate("Rules"))
rules.addremove = true
rules.anonymous = false
rules.template = "cbi/tblsection"

o = rules:option(Flag, "enabled", translate("Enabled"))
o.default = "1"
o.rmempty = false

o = rules:option(Value, "name", translate("Name"))
o.rmempty = false
o.placeholder = "No games at night"

o = rules:option(Value, "days", translate("Days"))
o.rmempty = false
o.default = "1,2,3,4,5,6,7"
o.placeholder = "1,2,3,4,5"
o.description = translate("1=Monday … 7=Sunday, comma separated.")

-- 用 "Start time" / "End time" 而不是 "Start" / "End"：
-- 后者在 base 翻译目录里已译为"启动"，重复定义会与之冲突（取哪个不确定）。
o = rules:option(Value, "start", translate("Start time"))
o.rmempty = false
o.default = "21:00"
o.placeholder = "21:00"

o = rules:option(Value, "end", translate("End time"))
o.rmempty = false
o.default = "07:00"
o.placeholder = "07:00"
o.description = translate("If end is earlier than start, the window crosses midnight.")

o = rules:option(DynamicList, "domain", translate("Domains"))
o.rmempty = false
o.placeholder = "example.com"

return m

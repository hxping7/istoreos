module("luci.controller.unishare", package.seeall)

function index()
    entry({"admin", "nas", "unishare"}, cbi("unishare"), _("UniShare"), 6).dependent = false
end

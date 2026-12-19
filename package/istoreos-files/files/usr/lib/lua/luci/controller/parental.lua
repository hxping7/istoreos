module("luci.controller.parental", package.seeall)

function index()
    entry({"admin", "services", "parental"}, cbi("parental"), _("Parental Control"), 60).dependent = false
end

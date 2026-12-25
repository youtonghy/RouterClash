setfenv(1, require "luci.routerclash.api.env")

local schema = require "luci.routerclash.api.settings_schema"

local CUSTOM_FILES = {
	hosts = "/etc/routerclash/custom/routerclash_custom_hosts.list",
	rules = "/etc/routerclash/custom/routerclash_custom_rules.list",
	rules_2 = "/etc/routerclash/custom/routerclash_custom_rules_2.list",
	sniffer = "/etc/routerclash/custom/routerclash_custom_sniffer.yaml",
	local_network = "/etc/routerclash/custom/routerclash_custom_localnetwork_ipv4.list",
	local_network6 = "/etc/routerclash/custom/routerclash_custom_localnetwork_ipv6.list",
	firewall = "/etc/routerclash/custom/routerclash_custom_firewall_rules.sh",
}
local CUSTOM_FILE_MAX = 512 * 1024
local KILL_SWITCH = "/usr/share/routerclash/routerclash_killswitch.sh >/dev/null 2>&1"

local function reply(data, status)
	if status then HTTP.status(status, data.error or "Error") end
	HTTP.prepare_content("application/json")
	HTTP.write_json(data)
end

function settings_get()
	local values = {}
	for key in pairs(schema) do
		local value = uci:get("routerclash", "config", key)
		if value ~= nil then values[key] = value end
	end
	reply({ values = values })
end

function settings_set()
	local input = json.parse(HTTP.formvalue("values") or "")
	if type(input) ~= "table" then
		return reply({ error = "invalid values" }, 400)
	end

	for key, value in pairs(input) do
		local kind = schema[key]
		if not kind then
			return reply({ error = "unknown option " .. tostring(key) }, 400)
		end
		if kind == "list" and type(value) ~= "table" or kind == "value" and type(value) ~= "string" then
			return reply({ error = "invalid type for " .. key }, 400)
		end
		if key == "core_type" then
			if value ~= "Meta" and value ~= "Concord" then
				return reply({ error = "invalid core_type" }, 400)
			end
			if value ~= core_type() and check_core(value) ~= "1" then
				return reply({ error = "Target core is not downloaded yet; switch and download it on the Update page first" }, 400)
			end
		end
		if value == "" or (kind == "list" and #value == 0) then
			uci:delete("routerclash", "config", key)
		else
			uci:set("routerclash", "config", key, value)
		end
	end

	uci:commit("routerclash")
	if input.core_type ~= nil then
		SYS.call("rm -f /tmp/routerclash.change >/dev/null 2>&1")
	end
	if input.kill_switch ~= nil then
		SYS.call(KILL_SWITCH)
	end
	reply({ ok = true })
end

-- Temporary escape hatch while the proxy is down, and the way back from it.
function kill_switch_action()
	local action = HTTP.formvalue("action")
	if action ~= "bypass" and action ~= "resume" then
		return reply({ error = "invalid action" }, 400)
	end
	SYS.call("/usr/share/routerclash/routerclash_killswitch.sh " .. action .. " >/dev/null 2>&1")
	reply({ state = (nixio.fs.readfile("/var/run/routerclash_ks.state") or ""):gsub("%s+", "") })
end

function custom_file_get()
	local path = CUSTOM_FILES[HTTP.formvalue("id") or ""]
	if not path then return reply({ error = "unknown file" }, 404) end
	reply({ content = nixio.fs.readfile(path) or "" })
end

function custom_file_save()
	local path = CUSTOM_FILES[HTTP.formvalue("id") or ""]
	local content = HTTP.formvalue("content")
	if not path then return reply({ error = "unknown file" }, 404) end
	if type(content) ~= "string" or #content > CUSTOM_FILE_MAX then
		return reply({ error = "invalid content" }, 400)
	end
	if not nixio.fs.writefile(path, (content:gsub("\r\n", "\n"))) then
		return reply({ error = "write failed" }, 500)
	end
	reply({ ok = true })
end

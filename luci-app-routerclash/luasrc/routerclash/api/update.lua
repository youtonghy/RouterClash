setfenv(1, require "luci.routerclash.api.env")

function save_corever_branch()
	if HTTP.formvalue("core_ver") then
		uci:set("routerclash", "config", "core_version", HTTP.formvalue("core_ver"))
	end
	if HTTP.formvalue("release_branch") then
		uci:set("routerclash", "config", "release_branch", HTTP.formvalue("release_branch"))
	end
	if HTTP.formvalue("smart_enable") then
		uci:set("routerclash", "config", "smart_enable", HTTP.formvalue("smart_enable"))
	end
	uci:commit("routerclash")
	return "success"
end

local function resolve_requested_core()
	local requested = HTTP.formvalue("core_type")
	if requested == "Concord" or requested == "Meta" then
		return requested
	end
	return core_type()
end

function core_download()
	local target = resolve_requested_core()
	local download_url = HTTP.formvalue("download_url")
	if download_url and download_url ~= "" then
		if not download_url:match("^https?://[%w%-%._~:/%?#@!%$&%(%)%*%+,;=%%]+$") then
			HTTP.status(400, "Bad Request")
			return
		end
		SYS.call(string.format("bash /usr/share/routerclash/routerclash_core.sh %s '%s' >/dev/null 2>&1 &", target, download_url))
	else
		SYS.call(string.format("bash /usr/share/routerclash/routerclash_core.sh %s >/dev/null 2>&1 &", target))
	end

end

function action_switch_core()
	local target = HTTP.formvalue("core_type")
	if target ~= "Meta" and target ~= "Concord" then
		HTTP.status(400, "Invalid core type")
		HTTP.prepare_content("application/json")
		HTTP.write_json({ error = "invalid core_type" })
		return
	end

	local current = core_type()
	if current == target then
		HTTP.prepare_content("application/json")
		HTTP.write_json({
			ok = true,
			core_type = current,
			status = "unchanged",
			restarted = false,
			downloading = false,
		})
		return
	end

	-- Download the target core first while the active core stays online; restarting before
	-- the binary exists would drop network access (especially with kill switch enabled).
	if check_core(target) ~= "1" then
		if target == "Concord" and concord_arch() == "" then
			HTTP.status(400, "Unsupported architecture")
			HTTP.prepare_content("application/json")
			HTTP.write_json({ error = "Official Concord binaries only support x86_64 and aarch64" })
			return
		end
		SYS.call(string.format("SWITCH_CORE_ON_SUCCESS=1 bash /usr/share/routerclash/routerclash_core.sh %s >/dev/null 2>&1 &", target))
		HTTP.prepare_content("application/json")
		HTTP.write_json({
			ok = true,
			core_type = current,
			target_core = target,
			status = "downloading",
			downloading = true,
			restarted = false,
		})
		return
	end

	uci:set("routerclash", "config", "core_type", target)
	uci:commit("routerclash")
	-- Force runtime YAML regeneration because Meta and Concord differ on runtime options.
	SYS.call("rm -f /tmp/routerclash.change >/dev/null 2>&1")

	local restarted = false
	if is_running() or service_running() == true then
		restarted = true
		SYS.call("/etc/init.d/routerclash restart >/dev/null 2>&1 &")
	end

	HTTP.prepare_content("application/json")
	HTTP.write_json({
		ok = true,
		core_type = target,
		status = restarted and "restarting" or "switched",
		downloading = false,
		restarted = restarted,
	})
end

function action_remove_all_core()
	SYS.call("rm -rf /etc/routerclash/core/* >/dev/null 2>&1")
end

function action_save_corever_branch()
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		save_corever_branch = save_corever_branch();
	})
end

function action_update()
	local c_arch = concord_arch()
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		core_type = core_type(),
		coremodel = coremodel(),
		corever = corever(),
		concord_arch = c_arch,
		concord_supported = c_arch ~= "",
		release_branch = release_branch(),
		pkg_type = fs.pkg_type(),
		coremetacv = coremetacv(),
		coreconcordcv = coreconcordcv(),
		opcv = opcv(),
		github_address_mod = fs.uci_get_config("config", "github_address_mod") or "0",
		cdn_list = fs.cdn_list(),
		chnr_mtime = (fs.get_resourse_mtime("/etc/routerclash/china_ip_route.ipset") or ""):gsub("%s+$", ""),
		chnr6_mtime = (fs.get_resourse_mtime("/etc/routerclash/china_ip6_route.ipset") or ""):gsub("%s+$", "");
	})
end

function action_chnroute_update()
	SYS.call("/usr/share/routerclash/routerclash_chnroute.sh >/dev/null 2>&1 &")
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		ok = true;
	})
end

function action_save_github_address_mod()
	local value = HTTP.formvalue("value") or ""
	uci:set("routerclash", "config", "github_address_mod", value)
	uci:commit("routerclash")
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		success = true;
	})
end

function action_save_custom_addr()
	local addr = HTTP.formvalue("addr") or ""
	addr = addr:gsub("^%s+", ""):gsub("%s+$", "")
	local success = false
	if addr ~= "" and #addr <= 256 and addr:match("^https?://%S+$") then
		local list = {}
		local seen = {}
		local custom = uci:get("routerclash", "config", "github_addr_custom")
		if type(custom) == "table" then
			for _, v in ipairs(custom) do
				if v ~= "" and not seen[v] then
					seen[v] = true
					list[#list + 1] = v
				end
			end
		elseif type(custom) == "string" then
			for v in custom:gmatch("%S+") do
				if not seen[v] then
					seen[v] = true
					list[#list + 1] = v
				end
			end
		end
		if not seen[addr] then
			list[#list + 1] = addr
			uci:set_list("routerclash", "config", "github_addr_custom", list)
			uci:commit("routerclash")
		end
		success = true
	end
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		success = success;
	})
end

function action_last_version()
	local target = HTTP.formvalue("core_type")
	local meta_lv = coremetalv()
	local concord_lv = coreconcordlv(false)
	local active = (target == "Concord" or target == "Meta") and target or core_type()
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		corelv = active == "Concord" and concord_lv or meta_lv,
		core_meta_lv = meta_lv,
		core_concord_lv = concord_lv;
	})
end

function action_check_core()
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		core_status = check_core(HTTP.formvalue("core_type"));
	})
end

function action_coreupdate()
	HTTP.prepare_content("application/json")
	HTTP.write_json({
		coreup = coreup(resolve_requested_core());
	})
end

function action_version_history()
	local branch = HTTP.formvalue("branch") or "master"
	local force = HTTP.formvalue("force") == "1"
	local parsed = ov.fetch_version_history(branch, force)

	HTTP.prepare_content("text/plain; charset=utf-8")
	if parsed.plugin then
		for _, entry in ipairs(parsed.plugin) do
			entry.type = "plugin"
			write_padded(json.stringify(entry))
		end
	end
	if parsed.core_meta then
		for _, entry in ipairs(parsed.core_meta) do
			entry.type = "core_meta"
			write_padded(json.stringify(entry))
		end
	end
	if parsed.core_smart then
		for _, entry in ipairs(parsed.core_smart) do
			entry.type = "core_smart"
			write_padded(json.stringify(entry))
		end
	end
	local complete_line = {complete = true}
	if parsed.error then
		complete_line.error = parsed.error
	end
	write_padded(json.stringify(complete_line))
end

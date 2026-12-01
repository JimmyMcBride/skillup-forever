local Watch = dofile("tests/sim/state_guard.lua")
local Secure = dofile("tests/sim/secure_flows.lua")

return function(declare, addon)
	return function(name, options, exercise)
		declare(name, options, function(sim)
			local guard = Watch(sim, addon)
			local ok, err = xpcall(function()
				Secure.prepare(sim)
				exercise(sim, guard.probe)
				Secure.bag(sim, guard.probe)
				Secure.bank(sim, guard.probe)
			end, debug.traceback)
			local writes, reads, violations = guard.stop()
			print(
				("%s: %d allowed write sites, %d unlisted write sites, %d secure taint reads"):format(
					name,
					#writes,
					#violations,
					#reads
				)
			)
			if os.getenv("SKILLUP_SIM_TRACE") == "1" then
				print(table.concat(writes, "\n"))
			end
			for _, read in ipairs(reads) do
				print(read)
			end
			assert(ok, err)
			assert(#violations == 0, table.concat(violations, "\n"))
		end)
	end
end

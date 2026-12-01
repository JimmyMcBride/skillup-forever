-- luacheck: read globals scenario ADDON
local ForeverCore = dofile("tests/forever_core.lua")
local Watch = dofile("tests/sim/frame_mutation_guard.lua")

scenario("every surface, in and out of combat and across a reload", { addons = ForeverCore.addons() }, function(sim)
	local stopWatching = Watch(sim, ADDON)
	sim:exercise()
	local violations = stopWatching()
	assert(violations == "", violations)
end)

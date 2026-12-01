-- Check direct method calls on frames created by the client, including unnamed child frames.
local function Watch(sim, addon)
	local G = sim.G
	local call = G.__fsi_callm
	local violations = {}
	local allowed = {
		{
			method = "Show",
			frame = function(frame)
				return frame == G.GameTooltip or frame == G.ItemRefTooltip
			end,
			reason = "Tooltip display is part of the client tooltip API. This guard targets page activation.",
		},
		{
			source = addon .. "/UI/Route.lua",
			method = "SetText",
			frame = function(frame)
				local page = G.ProfessionsFrame and G.ProfessionsFrame.CraftingPage
				return page and frame == page.RecipeList.SearchBox
			end,
			reason = "Existing recipe search under investigation in #1062. The simulator queues OnTextChanged "
				.. "and showed secure bag use. This entry records the existing call pending live evidence.",
		},
		{
			source = addon .. "/UI/AuctionSearch.lua",
			method = "SetSearchText",
			frame = function(frame)
				return frame == G.AuctionHouseFrame
			end,
			reason = "The auction reagent scenario exercises the native setter and verifies secure bag use.",
		},
	}

	for _, entry in ipairs(allowed) do
		assert(entry.reason and entry.reason ~= "", "frame mutation exceptions need an explanation")
	end

	rawset(G, "__fsi_callm", function(frame, method, ...)
		local state = sim.widgets.state[frame]
		if
			sim.taint.current == addon
			and state
			and state.isFrame
			and not state.creator
			and (
				method == "SetText"
				or method == "SetSearchText"
				or method == "Init"
				or method == "Show"
				or method:sub(1, 6) == "Select"
			)
		then
			local site = debug.getinfo(2, "Sl")
			local source = site.source:sub(2)
			if source:sub(1, #addon + 1) == addon .. "/" then
				local permitted
				for _, entry in ipairs(allowed) do
					if
						method == entry.method
						and (not entry.source or source == entry.source)
						and entry.frame(frame)
					then
						permitted = true
						break
					end
				end
				if not permitted then
					local name = sim.taint.tablePath(frame) or state.name or state.kind
					violations[#violations + 1] = ("%s:%d called %s:%s"):format(source, site.currentline, name, method)
				end
			end
		end
		return call(frame, method, ...)
	end)

	return function()
		rawset(G, "__fsi_callm", call)
		return table.concat(violations, "\n")
	end
end

return Watch

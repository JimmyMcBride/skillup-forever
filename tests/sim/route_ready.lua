-- Route consumers redraw from planReady. Advance through the sliced work and the tracker's next render.
return function(sim, ns)
	local ready = false
	ns.WhenStaleObserver("auctionSearch", function()
		ready = not ns.RoutePlansPending()
	end)
	return function()
		for _ = 1, 600 do
			sim:advance(1 / 60)
			if ready then
				sim:advance(1 / 30)
				return
			end
		end
		assert(ready, "the planner publishes a completed route")
	end
end

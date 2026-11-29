-- Run from the repository root: luajit tests/rank_trainer_spec.lua
-- Issue #1057: a rank step went to any trainer whose cap covered the rank, so Expert Leatherworking named an
-- Artisan trainer in the Hinterlands. Over the shipped data, every rank step may resolve only to a trainer
-- whose own rank list holds that rank.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local c = Client.load({ auctionator = false })
local ns = c.ns
local Catalogue = ns.Catalogue

local function Teaches(skillLine, npcID, cap)
	for _, row in ipairs(ns.ProfessionTrainers[skillLine]) do
		if row[1] == npcID then
			for _, taught in ipairs(row[2]) do
				if taught == cap then
					return true
				end
			end
		end
	end
	return false
end

local checked = 0
for skillLine, ranks in pairs(ns.TrainerRanks) do
	for _, rank in ipairs(ranks) do
		local cap = rank[1]
		for _, npcID in ipairs(Catalogue.Trainers(skillLine, cap)) do
			checked = checked + 1
			equal(
				Teaches(skillLine, npcID, cap),
				true,
				("skill %d rank %d: trainer %d teaches it"):format(skillLine, cap, npcID)
			)
		end
	end
end
for skillLine, trainers in pairs(ns.ProfessionTrainers) do
	local caps = {}
	for _, rank in ipairs(ns.TrainerRanks[skillLine] or {}) do
		caps[rank[1]] = true
	end
	for _, row in ipairs(trainers) do
		for _, cap in ipairs(row[2]) do
			equal(caps[cap], true, ("skill %d trainer %d: rank %d is a known rank"):format(skillLine, row[1], cap))
		end
	end
end

-- The reported case: Leatherworking Expert is Telonis and Una, never the Artisan trainers.
local expert = Catalogue.Trainers(165, 225)
table.sort(expert)
equal(table.concat(expert, ","), "3007,4212,7870", "Expert Leatherworking trainers")
for _, artisan in ipairs({ 11097, 11098 }) do
	equal(Teaches(165, artisan, 225), false, "Artisan trainer " .. artisan .. " does not teach Expert")
end
equal(checked > 0, true, "the shipped rank trainers were read")
Client.report("rank_trainer_spec")

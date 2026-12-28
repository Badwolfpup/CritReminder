-- Which of the player's defensives suit a Defensive or a Big defensive call. (The window
-- "My spells..." that chose one spell per raid note lived here until 2026-12-11: the
-- order is now set once under Preferences > Defensive priority, DefPriority.lua, and for a
-- single event in the editor's panel.)
local _, ns = ...

local Choices = {}
ns.Choices = Choices

--- The player's own defensives for a Defensive or Big defensive call, in two lists: the
--- kind the call asks for first, the other kind after it (a player may want to save the
--- big one). Sorted by hand on the spell roles page: "s" small, "b" big, some are both.
--- A third list holds the defensives that are sorted as neither.
function Choices.Defensives(category)
	local wanted, other = category == "big" and "b" or "s", category == "big" and "s" or "b"
	local first, second, rest = {}, {}, {}
	for _, group in ipairs(ns.Pickers.SpellGroups({ role = "d" })) do
		for _, id in ipairs(group.ids) do
			if ns.Pickers.HasRole(id, wanted) then
				table.insert(first, id)
			elseif ns.Pickers.HasRole(id, other) then
				table.insert(second, id)
			else
				table.insert(rest, id)
			end
		end
	end
	return first, second, rest
end

--- Fills a menu with the spells to choose from for `category` ("offensive": the spec's
--- offensive spells; else defensives): the kind it asks for first, then the others, then (withItems) the healthstone and the potions in the bags.
--- skip(id) leaves one out; choose(id) is called on a click.
function Choices.Menu(root, category, withItems, skip, choose)
	local function Section(title, ids)
		local any = false
		for _, id in ipairs(ids) do
			if not (skip and skip(id)) then
				if not any then root:CreateTitle(title) end
				any = true
				root:CreateButton(select(2, ns.DefDisplay(id)) or ("Spell " .. id), function() choose(id) end)
			end
		end
	end
	if category == "offensive" then
		-- Use CDs: the offensive spells of the spec.
		local ids = {}
		for _, group in ipairs(ns.Pickers.SpellGroups({ role = "o" })) do
			for _, id in ipairs(group.ids) do table.insert(ids, id) end
		end
		Section("Offensive cooldowns", ids)
		return
	end
	local first, second, rest = Choices.Defensives(category)
	Section(category == "big" and "Big defensives" or "Defensives", first)
	Section(category == "big" and "Other defensives" or "Big defensives", second)
	Section("Not sorted as either", rest)
	if withItems then Section("Items", ns.DefensiveItems()) end
end

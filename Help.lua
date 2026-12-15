-- The "?" of a page: a window with a thorough walk through everything on that page, for
-- the one who wants to understand how it hangs together (a tooltip tells of one button
-- only). All the texts are here, one list of { heading, text } per page.
--
-- KEEP THEM TRUE: whenever a page changes, its tooltips and its text here change with it
-- (the user's rule, 2026-12-11; also in CLAUDE.md).
local _, ns = ...

local Help = {}
ns.Help = Help

Help.PAGES = {
	my = {
		title = "My Timeline",
		{ "What this tab is",
			"Your own reminders. Nothing on this tab is ever sent to anyone: it is your plan for your own spells, trinkets, potions and notes to yourself. During a fight each entry is shown as text (with a countdown) at its time, and can be read out.\n\nThe raid leader's plan for the whole raid is on the tab Raid Note. The two run together in a fight." },
		{ "The three kinds of timeline",
			"The list on the left holds your timelines.\n\n- Target dummy: starts by itself when you enter combat outside a boss fight. Good for practising an opener.\n- Custom: started by hand from the small control frame (\"Use in control frame\", then Play there, or /cr control).\n- Boss timelines: one per boss of the current raid and difficulty. Click a boss in the list and \"+ My timeline\". It starts by itself when that boss is pulled on that difficulty.\n\n\"+ New\" makes a target dummy or custom timeline. \"Active\" switches a timeline on or off without deleting it. \"Hide boss list\" and \"Maximize\" give the track more room." },
		{ "Adding entries",
			"The four buttons under the track add an entry at the next free time:\n\n- + Offensive: a spell that raises your damage (for a healer: healing cooldowns and externals). A small window opens with the spells sorted as offensive for your spec: click one.\n- + Defensive: a moment where you want a defensive, not one fixed spell. It is added at once; in the panel on the right you give it up to three spells in order of preference. In the fight you are shown the first of them that is ready. With no spells of its own it uses your Defensive order under Preferences > CD priority.\n- + Utility: spells that help the group, on-use trinkets (\"Trinket 1 / 2\" means whatever is in that slot) and potions or a healthstone from your bags.\n- + Text: any text at a time.\n\nIn the picker, right-click a spell to hide it from the list; \"Show hidden\" brings hidden ones back, \"Show all spells\" lists every spell of your class." },
		{ "The track",
			"The track shows the entries on a clock, one row (lane) per kind: Offensive, Defensive, Utility, Text. A marker's left edge is its time.\n\n- Drag a marker to change its time. Click it to select it.\n- Entries at the same time stack, up to three rows per lane.\n- Click a lane's name to fold it to a thin strip.\n- Zoom with \"+\", \"-\" and \"Fit\" (or Shift + mouse wheel). When zoomed in, move by dragging empty track or with the mouse wheel.\n\nUnder the track the same entries are listed in time order." },
		{ "The panel on the right",
			"It edits the selected entry, and every change applies at once (there is no Save):\n\n- Time, and which lane it belongs to.\n- Early warning: a heads-up some seconds before (\"Combustion in 10\").\n- Countdown: the last seconds are counted down on screen and by the voice.\n- Sound, the text shown instead of the spell's name, and the colour of a text.\n- Voice and what is said, for this one entry.\n- \"Change...\" opens the picker again to choose another spell. \"Remove\" deletes the entry." },
		{ "Boss timelines: phases, the boss's casts and damage",
			"A boss timeline is split into the boss's phases (tabs above the track). Each phase starts at 0:00 and begins in the fight when BigWigs or DBM reports the new stage; without a boss mod, at its planned time. Where a phase always starts at the same second it is on a timer, and its times are shown on the fight's clock. You can add, rename and remove phases, and /cr phase starts the next one by hand.\n\nThe row \"Boss\" shows when the boss casts what, worked out from logged kills: hover an icon for the spell. Right-click hides every cast of that ability, Shift + right-click that one cast. \"Boss: shown / hidden\" switches the row.\n\nThe thin row \"Damage\" and the faint bands under it mark where the raid takes the most damage (red = extreme, gold = large). Only bosses that have been analysed have them." },
		{ "Spells you use every time they are ready",
			"A spell you press on cooldown does not belong on a timeline at fixed times. Add it under Preferences > Auto tracking instead: you are then reminded each time it comes back. A use you plan here at a fixed time comes first: the tracked spell is held back for it (\"Don't use ...\")." },
		{ "Sharing and moving",
			"\"Export\" gives a timeline as text to copy; \"Import from text...\" reads one. \"Play\" runs the timeline now, to see and hear it. To move where the text and the queue of icons are on your screen: /cr unlock, drag, /cr lock." },
	},
	note = {
		title = "Raid Note",
		{ "What a raid note is",
			"The raid leader's plan for one boss on one difficulty: who uses which healing or raid cooldown when, and calls to the whole raid. It is sent to the group, and each player's addon shows only what concerns that player: rows for Everyone or for their role, and rows with their name.\n\nEverybody in the raid can look at a note they have received. Only its authors can change and send it (see Authors below)." },
		{ "Making a note",
			"Click the boss in the list on the left and \"+ Raid note\". A new note starts with the players of your active raid roster. Heroic and Mythic are separate notes. Or let the addon write a first draft (tab Generate Note), or import a plan from a raid planner (\"Import from text...\")." },
		{ "Planning in a raid planner: what to write",
			"A plan made in a raid planner such as Viserio is read by \"Import from text...\" (export it there in the Northern Sky format and paste it). Cooldowns need nothing special: a player and a spell at a time.\n\nPlanners have no raid calls of their own, so they are written as a text row. The text must be exactly one of these four, and nothing else on the row:\n- Defensive\n- Big defensive\n- Use CDs\n- Don't use CDs\n\nCapital letters, spaces and punctuation do not matter (\"big defensive\", \"Big Defensive!\" and \"BigDefensive\" are the same); another spelling such as \"Def\" or \"Use cooldowns\" is not read as a call. Who it is for is the row's target: Everyone, Tanks, Healers, DPS or one player.\n\nAny other text becomes a note text, shown as a raid warning to that group or player.\n\nYou need not plan the defensive calls in the planner at all: for an analysed boss the import offers one for every window of big damage that has none." },
		{ "What you can put in it",
			"- + Cooldown: a healing or raid cooldown of one player. The window shows a grid of the note's players and their cooldowns; a greyed one is still on cooldown at that time, from an earlier use in the note.\n- + Ext / Utility: an external (one player's spell on another, such as Ironbark on the tank; choose the target under \"On:\") or a utility spell for the group. The caster sees \"Spell on Name\", the target a quiet \"Spell from Name\".\n- + Raid event: a call to the raid. Defensive and Big defensive tell everyone what size of defensive is expected; each player is shown their own spell for it. Use CDs is the moment for offensive cooldowns. \"Don't use ... CDs\" (1.5, 2 or 3 minute cooldowns) is a text only. Choose who it is for: Everyone, Tanks, Healers, DPS or one player.\n- + Note text: any text, for a group or a player.\n\nA Defensive or Big defensive for Everyone is not shown to tanks, who look after their own; aim one at Tanks if you mean them." },
		{ "Use CDs and the players' auto tracking",
			"A Use CDs event does more than show a text. Every spell a player tracks automatically (Preferences > Auto tracking) is held back for it: if the spell would not be back in time, the player sees \"Save X for Use CDs\" instead of \"ready\". So nobody has to plan the important damage moment by hand.\n\nOn a ready check, the raid leader and the note's owner are told which players a Use CDs applies to who have auto tracking switched off for that difficulty, or track no spell at all." },
		{ "The track and the panel",
			"They work as on My Timeline: drag a marker to move it, click it to edit it in the panel on the right, where every change applies at once. The lanes are Cooldowns, Events, Text and, when used, Ext / Util. Cooldowns can be shown stacked or with rows per healer.\n\nA Defensive, Big defensive or Use CDs event is drawn with YOUR OWN first spell for it and the word Def, Big or CDs (a plain coloured tile if you have none), so every player sees their own spell there. Click such an event to set a spell order of your own for that one event; that stays open also in a note you cannot change." },
		{ "The boss's damage and \"Defensives...\"",
			"The rows \"Boss\" and \"Damage\" and the faint bands show the boss's casts and the hits where the raid takes the most damage (analysed bosses only). A hit is counted only when it is damage nobody can avoid: what lands on most of the raid at once. Damage you take by standing in something is left out. The bar starts the second the hit begins, and its tooltip names what does the damage. \"Defensives...\" lists every such hit, ticked where the note already has a Defensive or Big defensive for everyone: tick one to add the call, untick to take it away. A call is placed one second before the hit begins." },
		{ "Players and raid rosters",
			"\"Raid roster...\" is your own library of rosters (name, class, role, spec), never sent. \"Players...\" is the list of players in this one note, which is sent with it: add players from a roster or the group, set which talents change their cooldowns (\"Cooldowns...\" on a player, or \"Setup talents...\" for all of them in one window), and swap one player for another (\"Swap...\"): all rows move to the new player.\n\nA player who is missing, or who changed role, is offered as a swap on a ready check and before sending. After a role swap the note as it was is kept, and you are offered to go back when that player has their old role again.\n\nTalents: how long a cooldown is in the plan depends on the player's talents. The addon guesses: a talent that is not a choice counts as taken, a choice talent does not. \"Setup talents...\" (here, and in the import window before the note is saved) lists every planned cooldown that a talent makes shorter, with a tick box per talent. \"Save for future imports\" keeps what you ticked per player name, so the next plan you import with that player starts from it. That is kept on your account only." },
		{ "Authors: who may change and send",
			"The one who made the note is its owner. \"Authors...\" lists who else may change and send it: any author can tick co-authors for this note, and the owner can put someone on all their notes. Being raid leader or assist is not enough.\n\nFor everyone else the buttons are greyed out. \"My own copy\" makes a copy that is yours, for when no author is there." },
		{ "Errors, sending and receiving",
			"The red \"Errors (n)\" button appears when something is wrong: a cooldown used again before it is back, an assigned player who is not in the group, a spell a player cannot cast in their role. Look before sending.\n\n\"Send to raid\" sends the note to the group. The game blocks addon messages during a boss fight, so send before the pull. A received note is saved by itself. An update of a note you have is taken only from one of its authors; a new note from the raid leader or an assist.\n\nOn a ready check each player's addon checks that they have the spells and talents the note counts on, and tells the raid leader and the note's owner what is missing. The player is told in a box on screen that stays until it is closed, with the talent's icon: \"Take Seraphic Crescendo to match the raid note (Divine Hymn is planned every 2:00)\". The same check runs when a note arrives." },
		{ "Import and export",
			"\"Import from text...\" reads the addon's own text and the plan text of raid planners such as Viserio. A planner row whose text is exactly Defensive, Big defensive, Use CDs or Don't use CDs becomes that event. Before it is saved you choose a name and whether it is a new note or replaces one you have, the windows of big damage without a defensive call are offered as tick boxes, and cooldowns used too soon are listed.\n\n\"Export\" gives the note as text, first in the format raid planners such as Viserio and raid note addons such as Northern Sky read (time, phase, player and spell per row): paste it there. \"Crit Reminder\" in the same window gives the addon's own text instead, which carries everything in the note (talents, authors) and is what another player pastes into Import from text." },
	},
	generate = {
		title = "Generate Note",
		{ "What this tab does",
			"It writes a first draft of a raid note for you: which healing and raid cooldowns go where. The draft follows what ordinary raids do in logged kills of the boss: where the raid takes the most damage, how many cooldowns raids use there, and which. It is a starting point to change, not a finished plan." },
		{ "Boss and players",
			"Choose a boss; only bosses that have been analysed are listed, and the page shows the date of the data.\n\nThe players come from \"My raid group\" (name, class and role from the group; the spec is read from the game one player at a time, out of combat: \"Read the players again\") or from one of your saved raid rosters. The page works on a copy: nothing you change here changes the roster.\n\nPer player: a menu for the spec, \"Talents...\" for the talents that change a cooldown's length, and a tick box that takes the player out (bench). A healer without a spec stops the generation: set it first." },
		{ "Groups",
			"Some bosses split the raid into groups for a while. For such a boss you choose 1 to 4 groups. \"Split evenly\" deals out tanks, healers, melee and ranged in turn; click a player's group button to move them. While the raid is split each group is planned for itself: a cooldown helps its own group only. The groups are saved per boss, and are never part of the note." },
		{ "Generate and the preview",
			"\"Generate\" opens a preview: the plan on a timeline you can look at but not change. From the top: the clock, the boss's casts, the windows of damage (red = extreme, gold = large, with faint bands down over the rows), one row per player with the icons of their cooldowns, and a last row \"Defensives\" with the calls (blue = Defensive, magenta = Big defensive).\n\n\"< 1 min\", \"1 min >\" and the mouse wheel move it; the buttons 1, 2, 4 and 8 min choose how much is in view. To change the plan: close the preview, change the settings and generate again." },
		{ "Saving and exporting",
			"\"Save as raid note...\" asks for a name and whether it becomes a new note or replaces one you have, then opens it under Raid Note, where you change it like any note. \"Export...\" gives the plan in the text format raid planners read, with a Copy button." },
		{ "How the draft is made",
			"The windows with the most damage are filled first, with no more cooldowns than raids use there. Raid cooldowns of players who are not healers are placed only where raids really use them. The cooldowns that are left are spread out between the windows. Externals are not placed, and healers' gear is not taken into account." },
	},
	tracking = {
		title = "Auto tracking",
		{ "What it is",
			"For the spells you want to use every time they are ready. In combat you are reminded each time a tracked spell comes back after you used it, with the same text, countdown and voice as an entry of a timeline. You set it once for your spec, and it works with or without a timeline running. Only offensive spells can be tracked." },
		{ "Where it is on",
			"The tick boxes at the top: open world and target dummies, each dungeon difficulty and each raid difficulty. They are about auto tracking only; your timelines and raid notes always run where they belong. Out of combat nothing is said." },
		{ "The list, and how a spell is learned",
			"\"+ Add spell\" lists the offensive spells of your spec. Click an icon for its options, right-click to stop tracking it.\n\nThe addon measures each spell's cooldown itself, from your cast until the game says it is ready. So the first time you are only told \"ready\"; after that there can be a countdown. A spell whose cooldown varies a lot gets no countdown, only \"ready\". A spell that is simply ready when the fight starts is not announced: you cast it as the fight begins." },
		{ "The order: only one spell is read out",
			"The list is in your order of rank; \"< Earlier\" and \"Later >\" move the selected spell. When several tracked spells come ready close to each other, only the one highest in the list is read out, so you do not hear three names in a row.\n\n\"Time between spoken spells\" (5 to 10 s) is how close counts as together, and it counts both ways: a spell ready less than that BEFORE or AFTER a spell above it is not read out. A spell that comes at least that long after is read out, with a shorter countdown when it is tight: 5 s after gives 3, 2, 1; 6 s gives 4, 3, 2, 1; 7 s or more the whole countdown." },
		{ "\"With a spell above it\"",
			"For every spell but the first you choose what happens when it comes close to a spell above it:\n\n- Show it (not read out): text and icon, no voice.\n- Show it only when it is ready first: ready before the spell above it, it is a text until that one is read out; ready after it, nothing is shown.\n- Never show it: nothing. Here \"before\" reaches up to 15 s before the spell above it. For a spell you always cast together with that one.\n\nFarther apart than that, the spell is shown and read out as usual." },
		{ "The options of a spell",
			"Early warning and Countdown as for a timeline entry (they need a measured length), \"Shown as\" for another name on screen, and the \"Don't use\" text." },
		{ "When a tracked spell is held back",
			"- You planned the same spell at a fixed time in your own timeline, or the raid note gives it to you: the planned use comes first. If the spell would not be back for it, you see the \"Don't use\" line instead of \"ready\".\n- The raid note has a Use CDs event for you: every tracked spell that would not be back in time shows \"Save X for Use CDs\". One that will be back in time is announced as usual: use it.\n\nUntil a spell's length is measured, it is held for the last 30 s before a Use CDs. The warning comes about 5 s before the spell is ready, once, with its own sound (Audio), and is never read out." },
	},
	priority = {
		title = "CD priority",
		{ "What it is for",
			"A raid note does not tell you which spell to press for \"Defensive\", \"Big defensive\" or \"Use CDs\": it only says that it is time. Here you say which of your spells you want to be shown, in your own order, once for your spec." },
		{ "The three lists",
			"- Big defensive: your strongest defensives, strongest first.\n- Defensive: the smaller ones. A healthstone and potions can go here.\n- Use CDs: your offensive cooldowns. It starts empty.\n\nA defensive is in one of the two defensive lists only. They start with a suggestion, but you may move any defensive to either. \"Up\" and \"Down\" change the order, \"x\" takes a spell out, and the menu under a list adds one." },
		{ "What you are shown in a fight",
			"- Big defensive is called: the first of your big ones that is ready. If all are on cooldown, the first of your Defensive list.\n- Defensive is called: the first of your Defensive list that is ready. If none is, your big ones starting from the weakest.\n- Use CDs is called: the first of your Use CDs list that is ready, or the plain text \"Use CDs\" when the list is empty or nothing is ready.\n\nThe choice follows your cooldowns until the moment comes. If nothing is ready for a defensive call you see \"No defensive ready\"." },
		{ "A different order for one event",
			"In a raid note, click a Defensive, Big defensive or Use CDs event: the panel on the right has a row with up to three spells for that one event. They come first, then your usual order. It is yours alone, is never sent, and is kept when the note is updated." },
		{ "Also used by your own timelines",
			"A \"+ Defensive\" moment in your own timeline that has no spells of its own uses your Defensive order from here.\n\nWhich spells are HELD BACK before a Use CDs is not decided here: that is every spell you track under Auto tracking. This list only decides what is shown at the moment itself." },
	},
}

function Help.Has(page)
	return Help.PAGES[page] ~= nil
end

local WIDTH = 640
local win, content
local lines = {}

local function Line(index, template)
	local line = lines[index]
	if not line then
		line = content:CreateFontString(nil, "OVERLAY", template)
		line:SetJustifyH("LEFT")
		line:SetJustifyV("TOP")
		line:SetWordWrap(true)
		line:SetWidth(WIDTH - 60)
		lines[index] = line
	end
	line:SetFontObject(template)
	line:Show()
	return line
end

--- Open the walk through of `page` ("my", "note", "generate", "tracking", "priority").
function Help:Open(page)
	local W = ns.W
	local text = Help.PAGES[page]
	if not text then return end
	if not win then
		win = W.Window("CritReminderHelp", "Help", WIDTH, 600)
		W.Over(win)
		win:SetFrameStrata("DIALOG")
		local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", 16, -40)
		scroll:SetPoint("BOTTOMRIGHT", -32, 48)
		content = CreateFrame("Frame", nil, scroll)
		content:SetSize(WIDTH - 60, 10)
		scroll:SetScrollChild(content)
		win.scroll = scroll
		W.Footer(win)
		local close = W.Button(win, "Close", 80, 22, function() win:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -16, 14)
		Help.win = win
	end
	win.title:SetText("Help - " .. text.title)
	win.page = page
	for _, line in ipairs(lines) do line:Hide() end
	local y, used = 0, 0
	for _, section in ipairs(text) do
		used = used + 1
		local heading = Line(used, "GameFontNormal")
		heading:SetText(section[1])
		heading:SetTextColor(W.C.gold[1], W.C.gold[2], W.C.gold[3])
		heading:ClearAllPoints()
		heading:SetPoint("TOPLEFT", 0, -y)
		y = y + math.max(14, tonumber(heading:GetStringHeight()) or 14) + 6
		used = used + 1
		local body = Line(used, "GameFontHighlightSmall")
		body:SetText(section[2])
		body:SetTextColor(W.C.soft[1], W.C.soft[2], W.C.soft[3])
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", 0, -y)
		y = y + math.max(12, tonumber(body:GetStringHeight()) or 12) + 18
	end
	content:SetHeight(y)
	win.scroll:SetVerticalScroll(0)
	win:Show()
end

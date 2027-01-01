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
			"The list on the left holds your timelines.\n\n- Target dummy: starts by itself when you enter combat outside a boss fight. Good for practising an opener.\n- Custom: started by hand with \"Start\" on the timeline. The window then steps aside and a small box on screen has pause, stop and start over, and \"Open\" to bring the window back.\n- Boss timelines: one per boss of the current raid and difficulty. Click a boss in the list and \"+ My timeline\". It starts by itself when that boss is pulled on that difficulty.\n\n\"+ New\" makes a target dummy or custom timeline. \"Active\" switches a timeline on or off without deleting it. \"Hide boss list\" and \"Maximize\" give the track more room." },
		{ "Adding entries",
			"The four buttons under the track add an entry at the next free time:\n\n- + Offensive: a spell that raises your damage (for a healer: healing cooldowns and externals). A small window opens with the spells sorted as offensive for your spec: click one.\n- + Defensive: a moment where you want a defensive, not one fixed spell. It is added at once; in the panel on the right you give it up to three spells in order of preference. In the fight you are shown the first of them that is ready. With no spells of its own it uses your Defensive list on the Cooldowns tab.\n- + Utility: spells that help the group, on-use trinkets (\"Trinket 1 / 2\" means whatever is in that slot) and potions or a healthstone from your bags.\n- + Text: any text at a time.\n\nIn the picker, right-click a spell to hide it from the list; \"Show hidden\" brings hidden ones back, \"Show all spells\" lists every spell of your class." },
		{ "The track",
			"The track shows the entries on a clock, one row (lane) per kind: Offensive, Defensive, Utility, Text. A marker's left edge is its time.\n\n- Drag a marker to change its time. Click it to select it.\n- Entries at the same time stack, up to three rows per lane.\n- Click a lane's name to fold it to a thin strip.\n- Zoom with \"+\", \"-\" and \"Fit\" (or Shift + mouse wheel). When zoomed in, move by dragging empty track or with the mouse wheel.\n\nUnder the track the same entries are listed in time order." },
		{ "The panel on the right",
			"It edits the selected entry, and every change applies at once (there is no Save):\n\n- Time, and which lane it belongs to.\n- Early warning: a heads-up some seconds before (\"Combustion in 10\").\n- Countdown: the last seconds are counted down on screen and by the voice.\n- Sound, the text shown instead of the spell's name, and the colour of a text.\n- Voice and what is said, for this one entry.\n- \"Change...\" opens the picker again to choose another spell. \"Remove\" deletes the entry." },
		{ "Boss timelines: phases, the boss's casts and damage",
			"A boss timeline is split into the boss's phases (tabs above the track). Each phase starts at 0:00 and begins in the fight when BigWigs or DBM reports the new stage; without a boss mod, at its planned time. Where a phase always starts at the same second it is on a timer, and its times are shown on the fight's clock. You can add, rename and remove phases, and /cr phase starts the next one by hand. On a boss whose phases start on a timer (Ula'tek), everyone gets a red line \"Phase change soon: hold your CDs\" with the warning sound fifteen seconds before each of them; where a phase follows the boss's health there is no such warning, since nobody knows when it comes.\n\nThe row \"Boss\" shows when the boss casts what: hover an icon for the spell. Right-click hides every cast of that ability, Shift + right-click that one cast. \"Boss: shown / hidden\" switches the row. Point at a cast for what it does: the text is the dungeon journal's for the timeline's difficulty, so Heroic and Mythic show their own figures also when you plan outside the raid.\n\nThe thin row \"Damage\" and the faint bands under it mark where the raid takes the most damage (red = extreme, gold = large). An event is the few seconds in which the hits land, not the dot that ticks on afterwards: large is at least half a health bar per player in four seconds, extreme at least one and a half with nothing to soften it. The tooltip gives both figures. Only bosses that have been analysed have them.\n\nWhere this comes from: when the boss casts and how hard it hits was worked out by analysing public logs on Warcraft Logs, about ten kills per boss and difficulty. They are ordinary kills, not the fastest ones. In your own raid it can come a few seconds earlier or later." },
		{ "Spells you use every time they are ready",
			"A spell you press on cooldown does not belong on a timeline at fixed times. Add it to Offensive CDs on the Cooldowns tab instead: you are then reminded each time it comes back. A use you plan here at a fixed time comes first: the tracked spell is held back for it (\"Don't use ...\")." },
		{ "Sharing and moving",
			"\"Export\" gives a timeline as text to copy; \"Import from text...\" reads one. \"Play\" runs the timeline now, to see and hear it; it stops when you close the window, and \"Minimize\" keeps it running (on a custom timeline the button is \"Start\", see above). \"Minimize\" in the title bar hides the window and leaves a small box with \"Open\", so you can look at your screen without closing the addon; drag the box where you want it. To move where the text and the queue of icons are on your screen: \"Unlock & move\", drag, \"Lock position\"." },
	},
	note = {
		title = "Raid Note",
		{ "What a raid note is",
			"The raid leader's plan for one boss on one difficulty: who uses which healing or raid cooldown when, and calls to the whole raid. It is sent to the group, and each player's addon shows only what concerns that player: rows for Everyone or for their role, and rows with their name.\n\nEverybody in the raid can look at a note they have received. Only its authors can change and send it (see Authors below)." },
		{ "Making a note",
			"Click the boss in the list on the left and \"+ Raid note\". A new note starts with the players of your active raid roster. Heroic and Mythic are separate notes; a raid note cannot be made for LFR or Normal. Or let the addon write a first draft (tab Generate Note), or import a plan from a raid planner (\"Import from text...\")." },
		{ "Planning in a raid planner: what to write",
			"A plan made in a raid planner such as Viserio is read by \"Import from text...\" (export it there in the Northern Sky format and paste it). Cooldowns need nothing special: a player and a spell at a time.\n\nPlanners have no raid calls of their own, so they are written as a text row. The text must be exactly one of these, and nothing else on the row:\n- Defensive\n- Big defensive\n- Use CDs\n- Don't use CDs\n- Healthstone\n- Health potion\n\nCapital letters, spaces and punctuation do not matter (\"big defensive\", \"Big Defensive!\" and \"BigDefensive\" are the same); another spelling such as \"Def\" or \"Use cooldowns\" is not read as a call. Who it is for is the row's target: Everyone, Tanks, Healers, DPS or one player.\n\nAny other text becomes a note text, shown as a raid warning to that group or player.\n\nYou need not plan the defensive calls in the planner at all: for an analysed boss the import lists every window of big damage that has none, and you tick the ones you want a call for. None is ticked for you." },
		{ "What you can put in it",
			"- + Cooldown: a healing or raid cooldown of one player. The window shows a grid of the note's players and their cooldowns; a greyed one is still on cooldown at that time, from an earlier use in the note.\n- + Ext / Utility: an external (one player's spell on another, such as Ironbark on the tank or Leap of Faith on somebody slow; choose the target under \"On:\") or a utility spell for the group. The caster sees \"Spell on Name\", the target \"Spell from Name\" with a countdown, read out as chosen on their Cooldowns tab; without the tick \"Tell the target\" the target is told nothing. On the track of the one it is cast on it has a green frame. On the caster's screen the target's raid frame also lights up, from 3 seconds before the time until the spell is cast (at most 5 seconds after the time), whichever addon draws the raid frames. It can be switched off under Preferences, Appearance; /cr glow <name> tries it on a player in the group.\n- + Raid event: a call to the raid. Defensive and Big defensive tell everyone what size of defensive is expected; each player is shown their own spell for it. Use CDs is the moment for offensive cooldowns. \"Don't use ... CDs\" (1.5, 2 or 3 minute cooldowns) is a text only. Choose who it is for: Everyone, or any of Tanks, Healers, DPS and the note's players ticked together (all healers and Kalle; or Kalle, Eva and Lisa). Untick Everyone to choose others. Defensive, Big defensive and Use CDs for Everyone are not shown to tanks, who look after their own cooldowns: to call one for a tank, tick Tanks or the tank's name.\n- A spell that is both an external and one of your defensives (Ironbark, Pain Suppression, Lay on Hands): when the note plans it for you, it is not shown as your defensive at a call if it would then be on cooldown when the note needs it. The next one of your order is shown instead.\n- Healthstone and Health potion (among the raid events): for a moment where healing and nothing else is wanted. The choice is fixed: every player is shown that item, the other of the two if it is used, and the first of their defensives that is ready if both are. A player's own order for the event does not apply. Which potions are health potions is each player's Defensive list on the Cooldowns tab. In a raid planner write exactly Healthstone or Health potion.\n- + Note text: any text, for the same choice of who.\n\nA Defensive or Big defensive for Everyone is not shown to tanks, who look after their own; aim one at Tanks if you mean them." },
		{ "Use CDs and the players' offensive cooldowns",
			"A Use CDs event does more than show a text. Every offensive cooldown on a player's Cooldowns tab is held back for it: if the spell would not be back in time, the player sees \"Save X for Use CDs\" instead of \"ready\". So nobody has to plan the important damage moment by hand.\n\nOn a ready check, the raid leader and the note's owner are told which players a Use CDs applies to who have no offensive cooldown on their Cooldowns tab (tanks aside)." },
		{ "The track and the panel",
			"They work as on My Timeline: drag a marker to move it, click it to edit it in the panel on the right, where every change applies at once. The lanes are Cooldowns, Events, Text and, when used, Ext / Util. Cooldowns can be shown stacked or with rows per healer.\n\nA Defensive, Big defensive or Use CDs event is drawn with YOUR OWN first spell for it and the word Def, Big or CDs (a plain coloured tile if you have none), so every player sees their own spell there. Click such an event to set a spell order of your own for that one event; that stays open also in a note you cannot change." },
		{ "A healer of another class takes a healer's place",
			"Under \"Players...\", \"Swap...\" on a healer also lists healers of another class or spec (from the group, the note and your raid roster) who have no rows of their own in the note. Choosing one opens a window with proposals, since another class has other cooldowns. Nothing is saved until \"Use this\".\n\n- Straight swap: the new healer's healing cooldowns where the old healer's were, those on a damage event first, a major cooldown for a major one where the new healer has one (major = a cooldown longer than a minute). Where a major one could only be matched with a minor one, a line says so. The old healer's row is shown over the new healer's, and a line of text names every place that could not be matched.\n- Re-arrange: every damage event keeps as many healing cooldowns as it had. Where the new healer cannot cover one, a healing cooldown of another healer that is on no damage event is moved there, or one from an event that has more than before. Much can change, so the new plan is shown over the note as it is; changed rows have a bright frame. If an event still ends up short, a line says which and by how many, and a line tells of an event that has its number but fewer major cooldowns than before.\n- Generate new plan: the rules of Generate Note with the new healer; the note's calls, texts and externals are kept.\n- By hand: the old healer's healing cooldowns are taken out and you build the rest in the window. Drag one of the new healer's cooldowns from the row of icons onto the plan; drag any healer's cooldown to another time; right-click takes one away. A red frame and a line of text tell of a cooldown that is used again before it is back, and the lines above follow what you do.\n\nOnly healers' healing cooldowns are counted and moved; raid cooldowns of others (Darkness, Anti-Magic Zone) are extra and left alone. The number is what counts, not how big a cooldown is. It works on bosses the addon has damage events for (the gold and red bands). The note as it was is kept: \"Players...\" has a button to go back. Send the note to the raid afterwards." },
		{ "Healer backup: when a healer dies in the fight",
			"\"Healer backup...\" switches it on for the one note (off from the start) and is sent with the note, so everyone has the same setting: nothing can be sent in a boss fight, and every player's addon works the plan out alone from the note, who is dead and the fight's clock.\n\nOnly healers count, and only their healing cooldowns on a damage event (the gold and red bands). While a battle res is left nothing is changed: the healer is taken to be resurrected. The exception is the number of seconds in the window (5 from the start): when the dead healer's next healing cooldown on a damage event is closer than that, the plan is worked out again anyway. With no battle res left, and none coming in time, it is worked out again at once. A healer who is dead at the pull counts as dead.\n\nWorked out again means: the dead healer's coming healing cooldowns are taken out, and every coming damage event that is short gets a healing cooldown of another healer that is on no damage event, or one from an event with more than it had. A player whose cooldown is moved sees a red line \"Plan changed: <spell> at <time>\" and gets it at the new time. An event that still ends up short gets a warning for everyone 10 seconds before it, \"Only 2 healing CDs available\", and a call: a Defensive that is there becomes a Big defensive, and where there is none a Defensive is added.\n\nA healer who is resurrected after that fills what is still short ahead with the cooldowns they have; the changed plan stays. Nothing of it is saved: after the fight the note is as it was.\n\nDo all addons come to the same plan? They must, or the raid follows different plans. So after every fight with this on, each addon passes the others a fingerprint of the plan it ended with (between the addons: nobody sees it in chat), and the note's authors get a line in their own chat when a plan was worked out again, which nobody else sees: \"18 of 20 addons came to the same plan\", and who had another plan or saw no change at all. /cr backuplog prints the fights kept (the last 40). Try it on a few pulls and look at those lines before you rely on it." },
		{ "Groups: where the raid splits",
			"\"Groups...\" says when the raid is in groups and who goes where. \"+ Split\" adds a time in the fight (a fight can have several): choose the phase, from when to when, and how many groups, 2 to 4. \"Split evenly\" deals out tanks, healers, melee and ranged in turn; a click on a player's group button moves them to the next group. The players are listed group by group, and in a group tanks first, then healers, melee and ranged. It is sent with the note; only its authors change it.\n\n\"The groups cannot reach each other\": ticked, a battle res stays inside its group while the raid is split, so the battle res order is used group by group (the Battle res window shows who each group then has, and warns of a group with nobody). Untick it where the groups only stand in two heaps within range of each other: then nothing changes.\n\nA note saved from Generate Note brings the groups chosen there. A note from a raid planner has none until you add them; replacing a note by a new import keeps its groups.\n\n\"Sort raid groups\" moves the players between the raid's own groups as the split you are looking at has them. Nobody is moved until you press it, and only the raid leader and assists can, out of combat. A raid group holds five: with two groups, group 1 goes to raid groups 1 and 3 and group 2 to 2 and 4; with three, 1 and 4, 2 and 5, 3 and 6; with four, 1 and 5, 2 and 6. On Mythic only raid groups 1 to 4 are used, so players who do not fit in a raid group of their own share the last one, and the chat says who they are. Players who are not in the note stay where they are, unless their place is needed." },
		{ "Battle res: who resurrects, in order",
			"\"Battle res...\" keeps a list of the players who resurrect in combat, in order. Only the note's druids, death knights, warlocks and paladins can be added: the classes that can resurrect in combat. It is sent with the note. In the fight, every player's addon watches who is dead. When someone dies, the first living player of the list sees \"Res <name>\" in big red text at once, with a sound and the name read out, so nobody waits for somebody else. If two are dead, the second player of the list gets the second one. A player of the list who is dead is passed over. Nobody is told when no resurrection is left.\n\nEveryone who dies counts: the addon does not judge who is worth a resurrection, so the raid leader's call still comes first." },
		{ "A time of your own for a row",
			"In a note that is someone else's you can drag your own rows on the track: a cooldown planned for you, a call or a text that applies to you. The row then gets a time of your own and is drawn there; the note itself is not changed. Other rows cannot be dragged. The same time can be typed in the panel.\n\nClick a row of a note that applies to you: a cooldown planned for you, or a call or text you are shown. The panel has \"Your own time\", for when the note has it a little off for how you play. You are then reminded at your time. Nothing in the note changes, it is never sent with the note, and it is kept when the note is updated, until the author moves that row. \"Reset\" goes back to the note's time. It works in a note you cannot change too.\n\nA call or a text is yours alone. A cooldown planned for you matters to everyone's plan, so on the next ready check the note's owner is asked (any other author if the owner is not there): \"Use theirs\" changes the note and sends it to everyone, \"Keep the note's\" takes your own time away, and Skip leaves both as they are; the question then comes back only if you change the time once more.\n\nFor the note's owner: a player who moved one cooldown gives a question with three buttons. A player who moved several gives one window with every moved cooldown and the same three choices beside each; choose for every one and press OK. The note is then sent once." },
		{ "What a ready check tells",
			"On a ready check every player's addon looks at the active notes and reports:\n\n- A cooldown the note plans for a player who does not have the spell, or not the talent the plan counts on. The player gets a box on screen; the raid leader and the note's owner a line in chat.\n- Players the note plans for who are not in the group, with an offer to give their rows to someone who is.\n- A Use CDs for a player, not a tank, who has no offensive cooldown on their Cooldowns tab.\n- A cooldown a player has given a time of their own (see above).\n- Who did not answer at all (the addon is not installed or is switched off), who does not have the note active, and who has an older version of the addon than the newest in the group. If it is your own version that is old, you are told just that.\n\nThe last three are told to the raid leader and the note's owner, a few seconds after the ready check." },
		{ "The boss's damage and \"Defensives...\"",
			"The rows \"Boss\" and \"Damage\" and the faint bands show the boss's casts and the hits where the raid takes the most damage (analysed bosses only). A hit is counted only when it is damage nobody can avoid: what lands on most of the raid at once. Damage you take by standing in something is left out. The bar starts the second the hit begins, and its tooltip names what does the damage. \"Defensives...\" lists every such hit, ticked where the note already has a Defensive or Big defensive for everyone: tick one to add the call, untick to take it away. A call is placed one second before the hit begins.\n\nThe casts and the hits were worked out by analysing public logs on Warcraft Logs, about ten ordinary kills per boss and difficulty." },
		{ "Players and raid rosters",
			"\"Raid roster...\" is your own library of rosters (name, class, role, spec), never sent. \"Players...\" is the list of players in this one note, which is sent with it: add players from a roster or the group, set which talents change their cooldowns (\"Cooldowns...\" on a player, or \"Setup talents...\" for all of them in one window), and swap one player for another (\"Swap...\"): all rows move to the new player.\n\nA player who is missing, or who changed role, is offered as a swap on a ready check and before sending. After a role swap the note as it was is kept, and you are offered to go back when that player has their old role again.\n\nTalents: how long a cooldown is in the plan depends on the player's talents. The addon guesses: a talent that is not a choice counts as taken, a choice talent does not. \"Setup talents...\" (here, and in the import window before the note is saved) lists every planned cooldown that a talent makes shorter, with a tick box per talent. \"Save for future imports\" keeps what you ticked per player name, so the next plan you import with that player starts from it. That is kept on your account only." },
		{ "Authors: who may change and send",
			"The one who made the note is its owner. \"Authors...\" lists who else may change and send it: any author can tick co-authors for this note, and the owner can put someone on all their notes. Being raid leader or assist is not enough.\n\nFor everyone else the buttons are greyed out. \"My own copy\" makes a copy that is yours, for when no author is there." },
		{ "Errors, sending and receiving",
			"The red \"Errors (n)\" button appears when something is wrong: a cooldown used again before it is back, an assigned player who is not in the group, a spell a player cannot cast in their role. Look before sending.\n\n\"Send to raid\" sends the note to the group. The game blocks addon messages during a boss fight, so send before the pull. A received note is saved by itself. An update of a note you have is taken only from one of its authors; a new note from the raid leader or an assist.\n\nOn a ready check each player's addon checks that they have the spells and talents the note counts on, and tells the raid leader and the note's owner what is missing. The player is told in a box on screen that stays until it is closed, with the talent's icon: \"Take Seraphic Crescendo to match the raid note (Divine Hymn is planned every 2:00)\". The same check runs when a note arrives." },
		{ "Import and export",
			"\"Import from text...\" reads the addon's own text and the plan text of raid planners such as Viserio. A planner row whose text is exactly Defensive, Big defensive, Use CDs, Don't use CDs, Healthstone or Health potion becomes that event. Before it is saved you choose a name and whether it is a new note or replaces one you have, the windows of big damage without a defensive call are listed as tick boxes (none ticked: you choose), and cooldowns used too soon are listed.\n\n\"Export\" gives the note as text, first in the format raid planners such as Viserio and raid note addons such as Northern Sky read (time, phase, player and spell per row): paste it there. \"Crit Reminder\" in the same window gives the addon's own text instead, which carries everything in the note (talents, authors) and is what another player pastes into Import from text.\n\n\"Readable\" in the same window gives the plan as plain text for people: a row each with the time, who and what, to paste into a chat or a document. It cannot be imported." },
	},
	generate = {
		title = "Generate Note",
		{ "What this tab does",
			"It writes a first draft of a raid note for you: which healing and raid cooldowns go where. The draft follows what ordinary raids do on the boss: where the raid takes the most damage, how many cooldowns raids use there, and which. It is a starting point to change, not a finished plan.\n\nThis was worked out by analysing public logs on Warcraft Logs: about ten kills per boss for the damage, and about fifty for how healers and raids place their cooldowns. They are ordinary kills, not the fastest ones, since top raids often play differently." },
		{ "Boss and players",
			"Choose a boss; only bosses that have been analysed are listed.\n\nThe players come from \"My raid group\" (name, class and role from the group; the spec is read from the game one player at a time, out of combat: \"Read the players again\") or from one of your saved raid rosters. The page works on a copy: nothing you change here changes the roster.\n\nPer player: a menu for the spec, \"Talents...\" for the talents that change a cooldown's length, and a tick box that takes the player out (bench). A healer without a spec stops the generation: set it first." },
		{ "Groups",
			"Some bosses split the raid into groups for a while. For such a boss you choose 1 to 4 groups. \"Split evenly\" deals out tanks, healers, melee and ranged in turn; click a player's group button to move them. While the raid is split each group is planned for itself: a cooldown helps its own group only. The groups are saved per boss, and are never part of the note." },
		{ "Generate and the preview",
			"\"Generate\" opens a preview: the plan on a timeline you can look at but not change. From the top: the clock, the boss's casts, the windows of damage (red = extreme, gold = large, with faint bands down over the rows), one row per player with the icons of their cooldowns, and a last row \"Defensives\" with the calls (blue = Defensive, magenta = Big defensive).\n\n\"< 1 min\", \"1 min >\" and the mouse wheel move it; the buttons 1, 2, 4 and 8 min choose how much is in view. To change the plan: close the preview, change the settings and generate again." },
		{ "Saving and exporting",
			"\"Save as raid note...\" asks for a name and whether it becomes a new note or replaces one you have, then opens it under Raid Note, where you change it like any note. \"Export...\" gives the plan in the text format raid planners read, with a Copy button." },
		{ "How the draft is made",
			"The windows with the most damage are filled first, with no more cooldowns than raids use there. Raid cooldowns of players who are not healers are placed only where raids really use them. The cooldowns that are left are spread out between the windows. Externals are not placed, and healers' gear is not taken into account." },
	},
	cooldowns = {
		title = "Cooldowns",
		{ "What this page is for",
			"Your cooldowns for the spec you are in, in three lists, each in your own order: the numbers over the icons, 1 is the one that matters most. The page does three things:\n\n- It reminds you of your offensive cooldowns every time they come back.\n- It decides which spell you are shown when a raid note calls \"Use CDs\", \"Big defensive\" or \"Defensive\": the note only says that it is time, never which spell.\n- It is where you choose how each spell is shown and read out." },
		{ "The three lists",
			"- Offensive CDs: the spells you want to use every time they are ready. They are tracked: in combat you are reminded when one comes back after you used it. They are also your spells for the raid leader's \"Use CDs\".\n- Big defensive: your strongest defensives.\n- Defensive: the smaller ones. A healthstone and potions can go here.\n\nFor a damage spec the Offensive CDs list starts with the spec's usual cooldowns, those you have talented, the ones with a cooldown longer than a minute first, so they are tracked without you doing anything. It is only a start: take off what you do not want, add what is missing, and put them in your own order. \"Reset to default spells\" empties the list and fills it that way again, for after a change of talents. A healer's list starts empty. For a tank all three lists start empty: add what you want to be shown.\n\nThe menu at the end of a list adds a spell, a right-click on an icon takes it off. A defensive is in one of the two defensive lists only; they start with a suggestion (not for a tank), but you may put any defensive in either. Click an icon to select it: the arrows under it move it one step to the left or right, and its settings open on the right. An icon with a coloured frame has settings of its own." },
		{ "Externals on you",
			"When the raid note has somebody cast an external on you, such as Ironbark or Leap of Faith, you are reminded of it as of a spell of your own: \"Ironbark from Kalle\" on screen, and \"Ironbark, in 5, 4, 3, 2, 1\" read out. So you know that it is coming: you can save your own defensive, or be ready to be moved.\n\n\"How they are announced\" opens the settings on the right: read out, a sound effect or text only, and the countdown with its length. They are the same for every external, and follow Default until you change something. Take the tick away and you are told nothing of them." },
		{ "Default, and settings of a spell",
			"\"Test it\" hides this window, as \"Unlock & move\" does, and shows the reminder on screen from start to end as in a fight, with its text, countdown and sound; press \"Stop test\" in the small box and it is gone at once and the window is back. \"Hear it\" plays the sound only.\n\nThe row \"Default\" is how a reminder is shown and read out for every spell you have not changed, also the ones in your timelines and from raid notes. Click a spell and change something, and that spell has settings of its own from then on; \"Same as Default\" drops them again. A spell's settings hold everywhere it comes up: tracked here, in your own timeline, or from a raid note." },
		{ "Voice, Sound or No sound",
			"One of the three per spell, never two:\n\n- Voice: the reminder is read out. The menu beside it chooses which voice, so that an important spell can have a voice of its own.\n- Sound: a sound effect instead of the voice, once when the text first shows and once at its time. The countdown is then text only.\n- No sound: text only." },
		{ "What a reminder is made of",
			"Three parts, each with \"Text + sound\" (shown and read out) or \"Text only\":\n\n- Name: always shown. Read out just before the countdown, so that you know what the numbers are for; the text comes on screen as the name is said, and the number beside it when the countdown begins.\n- Countdown: tick it and set how many seconds. Without it the reminder comes at its time, with no numbers.\n- Word at its time: Cast, Use or 0, when the countdown reaches its end.\n\nSo \"Combustion, in 5, 4, 3, 2, 1, Cast\" is name, countdown and word at its time, all with sound. The numbers said start from \"Count from\" (Preferences, Audio; 5 from the start), or from the countdown's own length when that is shorter." },
		{ "Two reminders are never read out at once",
			"When two reminders would be read out on top of each other, or less than a second apart, one of them is read out and the other is text only. Which one, in this order:\n\n1. Raid cooldowns and externals that a raid note has you cast.\n2. Big defensive.\n3. Offensive cooldowns, healing cooldowns and everything else.\n4. Defensive, and externals that others cast on you.\n\nOf two of the same kind, a use planned at a fixed time comes before a tracked spell, tracked spells go by their order in the list, and else the earlier one wins. A reading that has begun is never cut off. A spell set to Sound or No sound is never in the way of one that is read out." },
		{ "Where you are reminded of your offensive cooldowns",
			"The tick boxes: open world and target dummies, each dungeon difficulty and each raid difficulty. Where a box is unticked your offensive cooldowns are not announced when they come back. They are still saved for a raid note's \"Use CDs\" there, and your timelines and raid notes always run where they belong. Out of combat nothing is said." },
		{ "How a tracked spell is learned",
			"The addon measures each spell's cooldown itself, from your cast until the game says it is ready. So the first time you are only told that it is ready; after that there can be a countdown. A spell whose cooldown varies a lot gets no countdown. A spell that is simply ready when the fight starts is not announced: you cast it as the fight begins.\n\nA spell with several charges is told differently: you hear of it when a charge is back after you ran out, and a red line \"Spell: 2 charges back\" with the warning sound says when every charge is back, so that none is wasted." },
		{ "\"When it is tracked\": more for an offensive spell",
			"- Early warning: a first heads-up some seconds before the countdown.\n- Together with ... (not for the first spell): the spells with a lower number in the list, by name. The one closest in time decides. When both are ready, the one with the lower number is read out, and you choose what you see of this one. Show it (text and icon, no voice); show it only when it is ready first (a text until the other one is read out; nothing when it comes after); or never show it (nothing: for a spell you always cast together with that one).\n- Track on its own before, and after (not for the first spell): how many seconds before, and how many after, a spell with a lower number it must be ready to be read out too. Both are 8 from the start; before is 15 with \"Never show it\". They do not change the countdown, and they are never shorter than the two readings take. \"Don't track\" beside each: you see and hear nothing of the spell when it is ready before, or after, the one with the lower number." },
		{ "When a tracked spell is held back",
			"- You planned the same spell at a fixed time in your own timeline, or the raid note gives it to you: the planned use comes first. If the spell would not be back for it, you see the \"Don't use\" line instead.\n- The raid note has a Use CDs event for you: every offensive cooldown that would not be back in time shows \"Save X for Use CDs\". One that will be back in time is announced as usual: use it.\n\nUntil a spell's length is measured, it is held for the last 30 s before a Use CDs. The warning comes about 5 s before the spell is ready, once, with its own sound (Preferences, Audio), and is never read out." },
		{ "What you are shown for a raid note's calls",
			"- Use CDs: the first of your Offensive CDs that is ready, or the plain text \"Use CDs\" when the list is empty or nothing is ready.\n- Big defensive: the first of your big ones that is ready. If all are on cooldown, the first of your Defensive list.\n- Defensive: the first of your Defensive list that is ready. If none is, your big ones starting from the last.\n\nThe choice follows your cooldowns until the moment comes. If nothing is ready for a defensive call you see \"No defensive ready\". A \"+ Defensive\" moment in your own timeline that has no spells of its own uses your Defensive order too.\n\nFor one event of one raid note you can set another order: click the event in the note, and the panel on the right has a row with up to three spells. They come first, then your usual order. It is yours alone and is never sent." },
	},
	death = {
		title = "Deaths",
		{ "What this is",
			"When you die, a window opens at once and shows what killed you, how long you had to do something about it and which of your defensives were left. \n\nIt closes by itself if you are resurrected while the boss is still fighting. Drag it to where you want it and it opens there from then on. \"Show an example\" opens it on a made-up death." },
		{ "What it says",
			"The words follow how you died:\n\n- Avoidable damage: one ability that can be avoided did it. You see how many times it hit you and how long it went on.\n- One big hit: you see how many seconds you had to use a defensive before it, and how much less damage would have saved you.\n- Bled out: many smaller hits. You see which defensives were ready and would have kept you alive a little longer.\n\nThe seconds decide how it is put: from 2 seconds you had time, from 1 to 2 seconds you had to be quick, and under 1 second nobody has time to react, so nothing is said about what you should have used." },
		{ "Avoidable: who says so",
			"Two sources are used, and the window always names the one it went by: Crit Reminder's own list, where every ability has been gone through, and the game's own mark. The own list comes first. Point at a hit to see which of the two it is." },
		{ "Your defensives",
			"The defensives on your lists on the Cooldowns tab (for a tank with no spells on them, every defensive you have), and a healthstone and health potion if you had one. Each is Ready, back in so many minutes, or used so long before the death. A \"?\" means that the game did not tell: then nothing is claimed.\n\n\"Would have saved you\" is only said about a healthstone, and only when it can be worked out: it heals more than what killed you by, and you had 2 seconds or more." },
		{ "The hits",
			"The last hits you took, the oldest first and the killing blow last. The game gives at most ten, and no healing. The bar shows the health the hit took (red) and what was left (green). Between two hits you may have been healed, or lost health to something that is not among the ten." },
		{ "When the pull is over",
			"Then the game also tells how much avoidable damage you took in the whole pull and how many died before you, and that is added at the bottom. A window that is still open is updated where it is. If you had closed it, it opens again; the tick box here turns that off, and only that. With \"Earlier death\" and \"Later death\" you look through the deaths that are saved." },
		{ "Everyone's deaths",
			"Made for raid leaders, to go through a pull quickly. With \"Show the button after a pull\" ticked, a small button says how many died in the latest boss pull. It shows only out of combat, and only when somebody died. Drag it to where you want it; right-click takes it away until the next pull. /cr deaths opens the same list, also without the button.\n\nThe list has who died, when and from what, the first to die at the top. You choose the first 3, 4 or 5, or all. Click a player to see that death in the same window as your own, and go on to the next player at the bottom." },
		{ "What is sent to your raid",
			"The game does not tell what defensives other players had left. So when a boss pull you died in is over, your Crit Reminder sends the raid which of your defensives were ready and which were not. Nothing else about your death is sent.\n\nIn the list, \"nothing\" means that the player had no defensive left. For a player without Crit Reminder that place is empty, and only the hits are shown." },
		{ "Opening it yourself",
			"\"Create macro\" makes a macro to drag to an action bar. It opens your death in the latest pull, or says that you didn't die, with a button to the latest death there was. /cr death does the same, and /cr death last always opens the latest death.\n\nWhen you close the window after a death, a small button \"Show my death\" is left where it was: click it to open the window again, or right-click it to take it away. It goes by itself when you are alive and out of combat. The game's own Recap button opens the game's own recap, as always." },
	},
}

-- The "?" beside a heading: a few lines about that part only, for the one who wants to know
-- quickly (the user, 2026-12-31: a whole page of text is not read). Keep them short.
Help.PARTS = {
	offensive = {
		title = "Offensive CDs",
		{ "What this list does",
			"In a fight you are told each time one of these spells is ready again. The numbers are your order: 1 is the one that matters most.\n\nWhen the raid note says \"Use CDs\", you are shown the first spell in the list that is ready. A spell that would not be back in time for it: you are told to save it." },
		{ "Two spells ready at about the same time",
			"Only the one with the lowest number is read out. The other is shown as text and icon, without the voice.\n\n\"About the same time\" is less than 8 seconds apart. You can change that for each spell." },
		{ "Changing that for one spell",
			"Click the spell and look on the right, under \"Together with\" and the names of the spells with a lower number.\n\n\"When both are ready\" is what you see of the spell you clicked:\n\n- Show it (not read out): text and icon, no voice. This is the default.\n- Show it only when it is ready first: a text until the other spell is read out. If it is ready after the other one, you see nothing.\n- Never show it: you see nothing of it. For a spell you always use with the other one.\n\n\"Track on its own before\" and \"after\" are how many seconds before or after the other one it must be ready to be read out too. With \"Don't track\" you hear and see nothing of it then.\n\nSpell 1 does not have these choices: no spell comes before it." },
		{ "Changing the list",
			"Click a spell: the arrows under it move it one step to the left or right. Right-click a spell to take it off." },
	},
	countdown = {
		title = "Countdown",
		{ "What it does",
			"The last seconds before the time are counted down on screen, as many as you choose here." },
		{ "When the voice starts counting",
			"The voice starts at 5, unless you have changed it, also when the countdown is longer. With 10 seconds you see 10, 9, 8, 7, 6 on screen, and hear 5, 4, 3, 2, 1.\n\nYou change where it starts under Preferences, Audio: \"Count from\"." },
		{ "Two spells close together",
			"How far apart two of your offensive cooldowns must be for both to be read out is not set here. Click the spell in \"Offensive CDs\" and use \"Track on its own before\" and \"after\"." },
	},
	-- ({me} = the selected spell, {other} = number 1 in the list: Cooldowns.PartWords.)
	apart = {
		title = "Track on its own before / after",
		words = function() return ns.Cooldowns.PartWords() end,
		{ "What they do",
			"When {me} and {other} are ready close to each other, only {other} is read out: it has the lower number in \"Offensive CDs\". Here you choose how close that is. Farther apart, {me} is read out as usual." },
		{ "Track on its own before",
			"For when {me} is ready before {other}. It is read out if {other} still has at least this many seconds left.\n\nExample with 15 seconds: {other} has 20 seconds left. {me} is read out, so use it now. If {other} has 10 seconds left, {me} is not read out." },
		{ "Track on its own after",
			"For when {me} is ready after {other}. It is read out if it is ready at least this many seconds later.\n\nExample with 8 seconds: {me} is ready 10 seconds after {other}. It is read out. If it is ready 5 seconds after, it is not." },
		{ "Don't track",
			"Tick it and you see and hear nothing of {me} when it is ready before {other}, or after it, however far apart they are.\n\nThe closest in time decides which it is: if {other} was ready 60 seconds ago and is ready again in 20 seconds, {me} comes before it." },
		{ "With more spells in the list",
			"A spell is compared with every spell that has a lower number, and the one closest in time decides: for \"before\" the one with the least time left, for \"after\" the one that was read out last." },
		{ "Good to know",
			"- When {me} is not read out, \"When both are ready\" decides what you see of it.\n- They do not change the countdown.\n- Two spells are never read out on top of each other. That takes about 8 seconds when the voice counts from 5, and about 6 when it counts from 3. If you choose less than it takes, the longer time is used.\n- Only a spell that is read out counts. One with a sound effect or no sound is not in the way (for \"Don't track\" it counts too).\n- How long the other spell has left is known when you have used it once, so that its cooldown has been measured.\n- Both are 8 seconds from the start; \"before\" is 15 with \"Never show it\"." },
	},
	big = {
		title = "Big defensive",
		{ "What this list does",
			"This is your order for when the raid note says \"Big defensive\". You are shown the first spell in the list that is ready: 1 if it is, else 2, and so on.\n\nIf none of them is ready, you are shown the first one that is ready in your Defensive list." },
		{ "Changing the list",
			"Click a spell: the arrows under it move it one step to the left or right. Right-click a spell to take it off. You decide which spells count as big." },
	},
	externals = {
		title = "Externals on you",
		{ "What this is for",
			"When the raid note has somebody cast an external on you, you are told before it comes, for example \"Ironbark from Kalle\". You need not press anything." },
		{ "Changing how you are told",
			"Click \"How they are announced\" and choose on the right: read out, a sound effect or text only, and how long the countdown is. It is the same for every external.\n\nWithout the tick you are told nothing of them." },
	},
	defensive = {
		title = "Defensive",
		{ "What this list does",
			"This is your order for when the raid note says \"Defensive\", and for a \"+ Defensive\" in your own timeline that you have not given spells of its own. You are shown the first spell in the list that is ready: 1 if it is, else 2, and so on.\n\nIf none of them is ready, you are shown one from your Big defensive list, starting with the last." },
		{ "Changing the list",
			"Click a spell: the arrows under it move it one step to the left or right. Right-click a spell to take it off. A healthstone and potions can be added here too." },
	},
}

function Help.Has(page)
	return Help.PAGES[page] ~= nil
end

-- Three text sizes (the user, 2026-12-15: the text was small to read): the smallest is
-- the game's small font, the others 3 and 6 points larger. The window grows with the
-- text, so the lines break where they did; only a screen too small for it changes that.
local WIDTH, HEIGHT = 640, 600
local BODY, HEADING = 10, 12 -- points at the smallest size
Help.SIZES = { { label = "Small", add = 0 }, { label = "Medium", add = 3 }, { label = "Large", add = 6 } }
local PART_WIDTH = 440 -- no wider: beside it the settings of the selected spell can be seen
local win, content
local lines = {}
local part

local function Size()
	local index = ns.db.editor.helpSize or 1
	return Help.SIZES[index] and index or 1
end

--- Width and height of the window, and of the text column, at a text size.
function Help.Measures(index)
	local scale = (BODY + Help.SIZES[index].add) / BODY
	local screenW, screenH = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
	local width, height = WIDTH * scale, HEIGHT * scale
	if screenW > 200 then width = math.min(width, screenW - 40) end
	if screenH > 200 then height = math.min(height, screenH - 40) end
	return math.floor(width), math.floor(height), math.floor(width) - 60
end

local function Line(parent, pool, index, points, column)
	local line = pool[index]
	if not line then
		line = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		line:SetJustifyH("LEFT")
		line:SetJustifyV("TOP")
		line:SetWordWrap(true)
		pool[index] = line
	end
	line:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", points, "")
	line:SetWidth(column)
	line:Show()
	return line
end

--- Writes the sections under each other in `parent`, with the lines of `pool`, `add` points
--- larger than the smallest size. Returns the height they take.
--- `words`: what stands for {name} in the texts.
local function Draw(parent, pool, sections, add, column, words)
	local W = ns.W
	local function Fill(text)
		return words and (text:gsub("{(%w+)}", words)) or text
	end
	for _, line in ipairs(pool) do line:Hide() end
	local y, used = 0, 0
	for _, section in ipairs(sections) do
		used = used + 1
		local heading = Line(parent, pool, used, HEADING + add, column)
		heading:SetText(section[1])
		heading:SetTextColor(W.C.gold[1], W.C.gold[2], W.C.gold[3])
		heading:ClearAllPoints()
		heading:SetPoint("TOPLEFT", 0, -y)
		y = y + math.max(HEADING + add + 2, tonumber(heading:GetStringHeight()) or 0) + 6
		used = used + 1
		local body = Line(parent, pool, used, BODY + add, column)
		body:SetText(Fill(section[2]))
		body:SetTextColor(W.C.soft[1], W.C.soft[2], W.C.soft[3])
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", 0, -y)
		y = y + math.max(BODY + add + 2, tonumber(body:GetStringHeight()) or 0) + 18
	end
	return y
end

local function Layout()
	local text = Help.PAGES[win.page]
	local index = Size()
	local add = Help.SIZES[index].add
	local width, height, column = Help.Measures(index)
	win:SetSize(width, height)
	content:SetWidth(column)
	for i, button in ipairs(win.sizes) do button:SetSelected(i == index) end
	content:SetHeight(Draw(content, lines, text, add, column))
end

local function DrawPart()
	local text = Help.PARTS[part.key]
	part.title:SetText(text.title)
	-- The text size chosen for the help, though never the smallest.
	local add = Help.SIZES[math.max(2, Size())].add
	local column = PART_WIDTH - 32
	local height = Draw(part.body, part.lines, text, add, column, text.words and text.words())
	part.body:SetSize(column, height)
	part:SetHeight(height + 44)
end

--- The short explanation of one part of a page (`Help.PARTS`), in a small window under
--- `anchor`; the same "?" once more closes it. The page can be used while it is open, so
--- that one can read and do at the same time.
function Help:TogglePart(key, anchor)
	if not Help.PARTS[key] then return end
	if part and part:IsShown() and part.key == key then
		part:Hide()
		return
	end
	if not part then
		part = ns.W.Window("CritReminderHelpPart", "Help", PART_WIDTH, 100)
		part:SetFrameStrata("DIALOG")
		part.body = CreateFrame("Frame", nil, part)
		part.body:SetPoint("TOPLEFT", 16, -44)
		part.lines = {}
		Help.part = part
	end
	part.key = key
	DrawPart()
	part:ClearAllPoints()
	part:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
	part:Show()
	part:Raise()
end

--- What an open explanation speaks of has changed: written again, or closed when there is
--- nothing left for it to speak of.
function Help:UpdatePart(key)
	if not (part and part:IsShown() and part.key == key) then return end
	if Help.PARTS[key].words() then DrawPart() else part:Hide() end
end

function Help:ClosePart()
	if part then part:Hide() end
end

--- Open the walk through of `page` ("my", "note", "generate", "cooldowns").
function Help:Open(page)
	local W = ns.W
	local text = Help.PAGES[page]
	if not text then return end
	if not win then
		win = W.Window("CritReminderHelp", "Help", WIDTH, HEIGHT)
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
		local label = W.Label(win, "Text size:", "GameFontDisableSmall")
		label:SetPoint("BOTTOMLEFT", 16, 19)
		win.sizes = {}
		for i, def in ipairs(Help.SIZES) do
			local button = W.Button(win, def.label, 70, 22, function()
				ns.db.editor.helpSize = i
				Layout()
				win.scroll:SetVerticalScroll(0)
			end)
			button:SetPoint("BOTTOMLEFT", 80 + (i - 1) * 74, 14)
			ns.Editor.Tip(button, "Text size", "How large the help text is. The window grows with the text, so the lines break in the same places. Remembered.")
			win.sizes[i] = button
		end
		Help.win = win
	end
	win.title:SetText("Help - " .. text.title)
	win.page = page
	Layout()
	win.scroll:SetVerticalScroll(0)
	win:Show()
end

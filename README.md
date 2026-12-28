<img src="icon.png" alt="" width="96">

# Crit Reminder

A World of Warcraft addon that tells you what to press, and when. It follows your own timeline, your cooldowns and the raid leader's plan, and shows and reads out each reminder in the fight. It works for every class and spec.

## What it does

- **Your cooldowns:** a reminder each time an offensive cooldown is ready again, in the order you choose, with a countdown.
- **Your own timeline:** plan spells, defensives, trinkets and potions at fixed times, per boss, next to what the boss casts. It is yours alone and is never sent to anyone.
- **Raid notes:** the raid leader plans healing cooldowns, externals and calls to the raid, and sends the plan to the group. Each player sees only what concerns them.
- **Simple calls:** on "Defensive", "Big defensive" or "Use CDs", each player is shown their own spell for it, the first one that is ready.
- **A first draft:** a raid note made from where raids take damage and place their cooldowns. For now there are such numbers for The Twin Fangs and Ula'tek on Mythic.
- **Ready check:** the raid leader is told who lacks the addon, the note, or a talent the plan counts on.
- **Your death:** a window with what killed you, whether it could be avoided, and which defensives you had left.

Reminders are text without a background, so nothing covers your screen. They are read out by a recorded voice, a sound effect or not at all, as you choose for each spell.

## Install

1. Download these two files:
   - [CritReminder.zip](https://github.com/Badwolfpup/CritReminder/releases/latest/download/CritReminder.zip): the addon itself.
   - [CritReminder-sounds.zip](https://github.com/Badwolfpup/CritReminder/releases/download/sounds/CritReminder-sounds.zip): the recorded voices and the sound effects, about 55 MB.
2. Close the game and open its folder for addons. It is usually `C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns`.
3. Unpack `CritReminder.zip` into the `AddOns` folder. It makes the folder `CritReminder` there.
4. Then unpack `CritReminder-sounds.zip` into the same `AddOns` folder. The sounds end up in their right place inside `CritReminder` by themselves.
5. Start the game and write `/cr` in chat, or click the minimap button. The first time, a short tour shows you around.

If you use **Extract All** in Windows, it suggests a new folder named after the zip file. Choose the `AddOns` folder itself instead, both times. When it is right, there is a file `AddOns\CritReminder\CritReminder.toc`.

### Update

Download `CritReminder.zip` again, unpack it into `AddOns` as before, replace all the files and restart the game. Your settings are kept. The sounds are only needed again when the [release notes](https://github.com/Badwolfpup/CritReminder/releases/latest) say so.

## Good to know

- It is for retail World of Warcraft, Midnight 12.1.
- No other addon is needed. With BigWigs or DBM, the phases of your timelines and raid notes follow the boss more exactly.
- To get a raid note, a player needs the addon too. Send the note before the pull: the game doesn't let addons send anything during a boss fight.
- Raid plans can be moved to and from raid planners that use the Northern Sky format, such as Viserio.
- Every page of the addon with something to explain has a **?** that walks you through it.
- It is planned for CurseForge too, but isn't there yet. You will still be able to download it here.
- The addon is still being tested, and some of the newest parts haven't been tried in a real raid yet.

## The code

The addon is written in Lua, and all of its code is here with its history. `Core.lua` holds the shared parts, `Engine.lua` runs a timeline in a fight, and `CritReminder.toc` lists the files in the order they load. No libraries are included.

To play, use the zip files above, not the green **Code** button: the recorded voices are not in the repository.

## License

The code is under the [MIT license](LICENSE.txt): use it, change it and share it, as long as the copyright notice comes along. These parts are not covered by it:

- **Animal sounds, boing, cuckoo and scream** in `Media/sounds` are recordings from [freesound.org](https://freesound.org), released by their makers as [CC0](https://creativecommons.org/publicdomain/zero/1.0/): [Mrthenoronha](https://freesound.org/people/Mrthenoronha/sounds/420449/) (dog), [nathan-osman](https://freesound.org/people/nathan-osman/sounds/686775/) (cat), [Sheyvan](https://freesound.org/people/Sheyvan/sounds/476040/) (rooster), [Slothfully_So](https://freesound.org/people/Slothfully_So/sounds/685067/) (rubber duck), [satoristudios3](https://freesound.org/people/satoristudios3/sounds/677221/) (sheep), [saha213131](https://freesound.org/people/saha213131/sounds/691476/) (goat), [shadoWisp](https://freesound.org/people/shadoWisp/sounds/269571/) (horse), [qubodup](https://freesound.org/people/qubodup/sounds/813114/) (crow), [JarredGibb](https://freesound.org/people/JarredGibb/sounds/233177/) (pig), [donblaxter](https://freesound.org/people/donblaxter/sounds/686447/) (squeaky toy), [1bob](https://freesound.org/people/1bob/sounds/717769/) (boing), [el_boss](https://freesound.org/people/el_boss/sounds/751702/) (scream) and [Navadaux](https://freesound.org/people/Navadaux/sounds/337828/) (cuckoo). The other sound effects are made for the addon and are under MIT.
- **The recorded voices**, in `Media/tour` and in the zip with sounds, are AI voices made with xAI's text-to-speech. [xAI's terms](https://x.ai/legal/terms-of-service-enterprise) apply to them.
- **Names, numbers and texts from the game** belong to Blizzard Entertainment. When bosses cast and hit, and how raids place their cooldowns, is worked out by analysing public logs on [Warcraft Logs](https://www.warcraftlogs.com).

Crit Reminder is a hobby project. The code is written by Claude, directed and tested by Adam Folke. It isn't made or endorsed by Blizzard Entertainment, CurseForge, BigWigs, DBM, Northern Sky, Viserio or Warcraft Logs.

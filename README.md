# Jukahama Suite - Work Orders

**Crafting work orders and services between players, without the trade channel.**

Post what you want crafted, offer what you can craft, and find each other on one board shared
across the realm and your guild. It all lives in a book-style window with four tabs; open it with
`/juka orders`.

*Requires [Jukahama Suite - Core](https://www.curseforge.com/wow/addons/jukahama-suite-core).*

## Features

- **Post work orders:** find the item you want by searching every craftable item at once, or by
  browsing its type and subtype (armor, weapons, consumables, enchants by gear slot). Choose who
  brings the materials, set your commission in gold, silver and copper, add a note, and post it
  (under your faction's wax seal).
- **Find services:** see the crafters online and every recipe each one knows. Filter by
  profession, fee and materials, or search for a recipe to find exactly who can make it.
- **Post services:** a card for each crafting profession you have. Tick who brings the materials,
  set your fee (the materials' cost is added when you bring them), write a note, and switch it
  on to go live. Your known recipes are found and shared automatically, and kept up to date as
  you learn more.
- **Fulfil work orders:** only the orders you can actually craft, checked against the recipes you
  know.
- **Settle it by whisper:** every post has a Whisper button; you agree the details and trade in
  the game's own trade window. No addon can hold gold or items, so nothing is ever traded for you.
- **Only what can be traded:** recipes for items that bind when picked up are left out (every
  enchant stays), so every order can be handed over.
- **Shared on the realm and in your guild:** posts reach everyone with the addon through a hidden
  channel and the guild, each switched on the settings page. Posts show only while their poster
  is online.

## Removing it

Remove the folder. Your posts stop being shared, and nothing else in the game changes.

## Source code

This addon is open source on GitHub: [Jk-Hamly/Jukahama-Suite-Work-Orders](https://github.com/Jk-Hamly/Jukahama-Suite-Work-Orders), one of the Jukahama Suite's repositories (one per addon). Its code is under the MIT License, so you are free to use, change and share it; the game data and art it ships keep their own licences (see its LICENSE.txt).

## Credits

The suite's data and art come from these sources, with thanks. Their licences travel with the
data that uses them.

- **Blizzard Entertainment**: World of Warcraft: Forever's art, interface templates and client
  data, which every window and the map's images are made from. World of Warcraft is a trademark of
  Blizzard Entertainment, Inc.; this suite is not affiliated with or endorsed by Blizzard.
- **MapGen**: the world and dungeon map images and zone data, rendered from the game client's
  files.
- **AI-generated art**: the Alliance and Horde wax seals on the work order page, made for the
  suite (not covered by the code's MIT License).
- **[forever-db](https://github.com/foreverfraddons/forever-db)** (GPL-3.0): WoW Forever's
  townsfolk, vendors and their stock, mailboxes, dungeon entrances, and the boats and zeppelins
  with their routes.
- **Data from [ForeverDB.net](https://foreverdb.net)** (GPL-3.0): the Warband Journal's dungeon
  and raid bosses and what each drops, with drop chances from players' kills in WoW Forever
  (Classic's from cMaNGOS classic-db where Forever has none).
- **[cMaNGOS classic-db](https://github.com/cmangos/classic-db)** (GPL-3.0): what each NPC does,
  vendors' stock, dungeons' levels, where instance entrances lead and where bosses stand.
- **WoW Forever and WoW Classic client tables** (from [wago.tools](https://wago.tools);
  Blizzard Entertainment's game data): where each instance portal stands, so every door of an
  instance has its own entrance, every recipe a work order can ask for, with its materials, and
  the flight masters the map finds the player from inside instances.
- **[Dungeon Journal](https://www.curseforge.com/wow/addons/dungeonjournal)** by Exehn: the idea of
  finding the player inside instances from the game's navigation distances to flight masters.
  The map's way of doing it is written anew, with none of its code.

Through forever-db:

- [QuestieDB (WoW Forever)](https://github.com/Questie/QuestieDB) (GPL-3.0)
- [VMaNGOS world database](https://github.com/vmangos/core) (GPL-2.0-or-later)
- [pfQuest database](https://github.com/shagu/pfQuest) (MIT)
- [AllTheThings (WoW Forever database)](https://github.com/ATTWoWAddon/AllTheThings) (MIT)
- WoW Forever client tables ([wago.tools](https://wago.tools), via AllTheThings): Blizzard
  Entertainment's game data
- [LegacyForever](https://github.com/cjber/legacy-forever) (GPL-3.0-or-later)
- [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) (GPL-3.0-or-later)
- [Drop Tables](https://github.com/valcheffnet/DropTables) (CC BY-SA 4.0), with Blackthornes
  Farmer (MIT), EG Link (CC BY 4.0) and Everloot (CC BY-SA 4.0) data
- WoW Forever client terrain ([wago.tools](https://wago.tools)), zone borders after OpenMap's
  method (MIT)

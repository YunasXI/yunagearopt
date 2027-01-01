# YunaGearOpt

An [Ashita v4](https://www.ashitaxi.com/) addon that scans all the gear on your character and lets you build and tweak your favorite sets directly in-game. Based on item stats (augments included), it automatically picks everything you need for optimized sets, and with a single click exports a complete file for your job:

- **LegacyAC** XML (Ashita)
- **LuAshitacast (LAC)** Lua (Ashita)
- **GearSwap** Lua (Windower)

YunaGearOpt is free for everyone. If it helps you, you can support it on **[Ko-fi](https://ko-fi.com/yunasxi)** ❤️ (or with the *Support YunaGearOpt* button in the addon).

## Installation

YunaGearOpt runs on **VanaCore** (as a VanaCore addon) and on **plain Ashita v4** (any server). The same zip works for both.

1. Download the latest `yunagearopt-x.y.z.zip` from [Releases](../../releases).
2. Extract it so you have:
   - VanaCore: `VanaCore\addons\vanacore\yunagearopt\`
   - Ashita: `Ashita\addons\yunagearopt\`
3. In game: `/addon load yunagearopt` (or add it to your boot script: VanaCore's `scripts\boot.txt`, Ashita's `scripts\default.txt`).

On VanaCore, YunaGearOpt updates itself from inside the game (`/ygo update`). On Ashita, download new versions from
[Releases](../../releases) and extract them over the old folder.

YunaGearOpt is made on CatsEyeXI (level 75): its Best in Slot lists and some item stats come from that server. On other
level-75 servers it still builds every set from the gear you own.

The repo is the addon exactly as installed: `yunagearopt.lua` is the entry (the addon's metadata and, on VanaCore, a
small layer over VanaCore's API), which loads `core.lua`, the main code (written against the Ashita addon API).

## Usage

Commands (`/ygo` or `/yunagearopt`):

| Command | Description |
| --- | --- |
| `/ygo` | Toggle the window (rescans your gear) |
| `/ygo scan` | Rescan your bags |
| `/ygo export` (or `xml`) | Export the LegacyAC XML for your main job |
| `/ygo warp` | Warp: uses a Scroll of Instant Warp if you have one, otherwise equips and uses your Warp Ring |
| `/nexus` | Equips your Nexus Cape and uses it when it is ready (teleport to your party leader); your sets come back after |
| `/crafter [craft]` | Puts on your **Crafting** set (window sidebar, CRAFTING: pick the craft, change any piece). Without a craft it uses the one picked there (Auto = the craft you have the most gear for); with one (woodworking, smithing, goldsmithing, clothcraft, leathercraft, bonecraft, alchemy, cooking, or gathering: mining, logging, harvesting, excavation, clamming, digging) it switches to it. Each craft has 5 versions with their own picks (skill-up, HQ, no HQ...): `/crafter gold 2` puts on version 2 of goldsmithing, `/crafter 3` version 3 of the craft you're on (pick and change them with the **Set 1-5** buttons in CRAFTING). Gear swaps pause until `/crafter` again |
| `/fishing` | Puts on your **Fishing** set (window sidebar, CRAFTING > Fishing gear: change any piece). Its picks are its own, so it never changes your Crafting set. Gear swaps pause until `/fishing` again |
| `/ygo jugs` | BST: show / hide the small **BST jugs** window (on by default while you are BST). Pick the jug for Call Beast and for Bestial Loyalty, then **SAVE** exports your BST file again (the kind you exported last) and reloads it. The lists show every CatsEyeXI jug up to your level with its pet (yours first). Sun Water and Fun Dip are only offered for Bestial Loyalty, which keeps the jug |
| `/ygo lac` | Export the LuAshitacast profile for your main job |
| `/ygo lacfolder [name]` | Optional: save LuAshitacast exports into a subfolder of your character folder (`config\addons\luashitacast\Name_ID\name\JOB.lua`), e.g. so your own base profile can load them. Nothing after it = back to the normal folder (the default) |
| `/ygo gs` (or `gearswap`) | Export the GearSwap Lua for your main job |
| `/ygo equip [set]` | Equip the current (or named) set |
| `/ygo lockstyle` (or `ls`) | Lock your job's Lockstyle set on (also done by itself after login and every job change) |
| `/ygo augcheck` | List every augmented piece you own and what the addon reads from it (saved to `augment_check.txt`) |
| `/ygo compact` | Toggle compact mode |
| `/ygo notice` | Show the notice again |
| `/ygo reload` | Reload data files |
| `/ygo update` | Check for a new version now (a card shows what is new and an UPDATE button) |
| `/ygo update back` | Go back to the version you had before the last update |
| `/ygo update off` / `on` | Stop / start checking for new versions when YGO loads |
| `/ygo debug <item>` | Dump how an owned item was parsed |

**Look**: the window uses YunaUI's style (Yuna Neon): dark violet panels, pink and violet like YunaUI's HP / MP bars, the AvantGarde font and a light running round the edge.

## Exports

Every export first opens a **Before you export** window. It lists exactly which files will be written (in red if one already exists and will be replaced) and lets you **Back up & export** (each existing file is kept as `NAME_backup_<date>` in the same folder), export without a backup, or cancel.

- **LegacyAC** (Ashita): saved to `legacyac/CharacterName_JOB.xml`, with a copy in `Ashita\config\LegacyAC\`. Load with `/la load CharacterName_JOB.xml`.
- **LuAshitacast** (Ashita): saved to `lac/CharacterName_JOB.lua` and straight into `Ashita\config\addons\luashitacast\CharacterName_ID\JOB.lua` (an existing profile is backed up first as `JOB_backup_<date>.lua`). Load with `/lac load`. Toggles: `/lac fwd pdt`, `mdt`, `hybrid`, `mb`, `th`.
- **GearSwap** (Windower): saved to `gearswap/CharacterName_JOB.lua`. Copy it to `Windower\addons\GearSwap\data\`.

**Your own code:** the LuAshitacast and GearSwap files end with a section marked `YOUR OWN CODE: start` / `YOUR OWN CODE: end`. Put your own aliases, toggles and commands there: YunaGearOpt keeps everything between those two lines when you export again, so you never have to redo them. A profile made before this section existed is backed up once (`JOB_backup_<date>.lua`) the first time you export, so you can move your changes into the section.

**Level sync gear:** every export also works out, for each set, your best gear at every lower level where your gear changes (only the slots that change; your weapons stay). In game the file picks it by your current level, so level sync, leveling up again or prestige need no new export, only new gear does. Turn it off or on with `/ygo levelsync off` / `/ygo levelsync on` (then export again). To see or change it, use **LEVEL < 75 >** in the set header (or `/ygo preview 52`): the cards show what that set wears at that level, and a piece you pick while previewing is used at that level and below (your normal set stays as it is). Shift + click moves 10 levels; back at your own level the normal view returns.

## Score and Best in Slot

Every set shows a score and how close it is to **Best in Slot** — the best gear for that job and set among the reference items (up to level 75, `bis_level` in `data.lua`). It is the same for everyone: your own pieces and their augments are not used for it, so your own set can even score above it:

- **Orange**: 90%+ of BiS (BiS / very good)
- **Yellow**: 70–89% (good)
- **Blue**: under 70% (medium, room to improve)

Each slot card shows its BiS piece (orange when you already own it); hover it for its stats. The BiS list is built in the background the first time you open the window.

### Best in Slot reference sets (`bis.lua`)

`bis.lua` holds hand-picked BiS sets taken from real CatsEyeXI XMLs (WAR, SAM, RDM, RNG, SCH, WHM, BRD, COR).
They are shown as the BiS for each set — in the ▼ dropdown and with **VIEW BIS SET** — even if you don't own the
pieces. Slots they don't list fall back to the automatic BiS. Add or edit sets there the same way.

### SCNM / Summit gear

Every job has a **2-hour set** with its Summit family (Apogee / Pinnacle / Apex — the 5-piece bonus is
*SP ability delay -5 min*), equipped when you use your 2-hour in all three exports. Apex Haidate (song duration)
and Apex Sune-Ate (song recast) are preferred for BRD songs, Apex Haidate (Phantom Roll +1) for COR rolls,
Pinnacle pieces for Berserk / Warcry / Meditate. Families and 2-hours are in `data.lua` (`summit`, `sp_abilities`).

Every export also has a **`/warp`** command (XML and LAC call `/ygo warp`, so keep YunaGearOpt loaded; the GearSwap file does it by itself), and puts your **Movement** set on while you run.

### More sets and rules

- **MNK**: Idle / PDT BiS, **Boost** (Temple Gloves +1, worn when you use Boost), **Chakra**, and **Counterstance**,
  which is worn on top of your engaged gear (TP, Hybrid, PDT, MDT) while the buff is up and comes off when you disengage.
- **BLU**: Physical / Magical / Debuff blue magic, Spectral Floe, Battery Charge and a **Refresh** idle set you switch on
  with `/refresh` (`//gs c refresh` in GearSwap, `/lac fwd refresh` in LAC). Melee sets keep your sword and shield after casting.
- **Artifact +1 / Relic +1**: 236 pieces are in the Best in Slot list with their max CatsEyeXI augment
  (Artifact Tier 3, Relic Rank 10 - `max_augments` in `data.lua`).
- **NIN**: Yoru Shuriken stays in the ammo slot in every set except weaponskills, which use Yetshila +1 (DEX) or
  Cinderstone (STR). **BRD**: one instrument (Gjallarhorn) in every set, so TP is never lost.
- **Adept Reforging**: all 69 Adept pieces (BLM, BRD, BST, DRG, DRK, GEO, NIN, PLD, RDM, RUN, SAM, THF, WAR, WHM) are in the
  Best in Slot list with their **full augment** (Tier 3, HQ), each only for its own job (`adept_augments` in `data.lua`).
- **PLD**: every spell puts on a **SIR** (spell interruption) set first, then **Flash**, **Reprisal** or **Phalanx** sets on top;
  every job ability puts on **Enmity** first, then its own piece (**Sentinel**, **Shield Bash / Chivalry**, **Rampart**, **Cover**);
  plus a Cure precast set. **Phalanx received**: when someone starts casting Phalanx on you (Phalanx II on you, or Phalanx from a
  party member), King's Cuisses / Phalanx-received gear goes on for 5-8 seconds - built into the LAC and GearSwap files, and for
  LegacyAC the addon does it with `/la set` (keep YunaGearOpt loaded).
- **DRG**: Jump / High Jump, Angon, Dragon Breaker, Ancient Circle, wyvern breath sets (a trigger piece on precast for
  Dia / Poison / Foot Kick / Barfire, a potency piece while the wyvern breathes), a Haste precast set that also covers
  Utsusemi, and Desert Boots while you run in earth weather.
- **Jailer torques** (Love, Prudence, Justice, Hope, Fortitude, Temp., Faith) are scored with their weapon skill bonuses
  for the weapon types your job uses.
- **BLU / WAR dual-wield weapons**: type **`/dw`** to toggle your dual-wield weapons on top of whatever set is active
- **WAR weapon sets**: pick the weapons in the *Great axe / Great sword / Dual wield swords / Dual wield axes / Staff* sets (Melee). In game **`/greataxe`**, **`/greatsword`**, **`/dwsword`**, **`/dwaxe`**, **`/staff`** put those weapons on and keep them through every set; the same command again frees them, **`/weapons`** goes to the next one. Sets you leave empty are not exported
  (BLU: Undulant Black + Blurred Rod +1, WAR: Brilliance + Blurred Rod +1). Type it again to switch back.
  GearSwap also accepts `//gs c dw`, LAC `/lac fwd dw`.
- **PUP**: automaton Tank and Ranged sets, Pummel (Stringing Pummel), TP, and the attachment list.
- **RNG / COR**: the BiS ranged weapons (Tonzoffun, Annihilator, Death Penalty) are used in ranged weaponskills,
  Preshot / Midshot and Quick Draw, and only if you own them. RNG has bow and gun versions of Preshot / Midshot, chosen by the
  weapon you are holding (`eq_range` in LegacyAC).
- **RDM**: BiS from your LuAshitacast profile, including the TP and dual-wield sets with their weapons.
- Crafting and synergy gear (Weaver's / Tanner's cuffs, smocks, aprons...) is ignored everywhere.
- Your explicit rules in `data.lua` (`preferred`) always beat the BiS reference, in your set and in the BiS view.

Exports are git-ignored. Only gear in bags LegacyAC can equip from (Inventory and Wardrobes) is usable; the addon warns about pieces stored elsewhere.

## Files

| File | Purpose |
| --- | --- |
| `yunagearopt.lua` | Entry: the addon's metadata; on VanaCore a small layer over VanaCore's API, on Ashita it just loads `core.lua` |
| `core.lua` | UI, set builder and exporters |
| `data.lua` | Item/stat data |
| `stats.lua` | Stat parsing |
| `augments.lua` | Augment parsing |
| `server_stats.lua` | Real base stats per item from the CatsEyeXI server, used before reading item descriptions |
| `fonts/` | AvantGarde (TeX Gyre Adventor, GUST Font License), the window's font |
| `LICENSE`, `NOTICE` | GNU GPL v3.0 and the author-credit term |

## Releases

Releases are created manually from the **Actions → Release** workflow. It bumps the version (patch by default; choose minor/major), tags it, and attaches `yunagearopt-<version>.zip`.

## Using YunaGearOpt in your own work

YunaGearOpt is made by **Yunas**. You are welcome to build on it, as long as you credit it:

- **Using its code or files** (code, gear data, layouts, artwork, in whole or in part): credit is **required**. Keep
  the `NOTICE` file and the credits in the files, and put this in your README:
  `Based on YunaGearOpt by Yunas - https://github.com/YunasXI/yunagearopt`
- **Inspired by its look or ideas** (your own code): please credit it the same way.

## Licence

YunaGearOpt is released under the GNU General Public License v3.0 (see `LICENSE`), with one additional term
(GPL-3.0 section 7(b)): the author credit must be kept (see `NOTICE`). The font in `fonts/` keeps its own licence
(GUST Font License).

Copyright (C) 2026 Yunas.

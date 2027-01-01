addon.name    = 'yunagearopt';
addon.author  = 'Yunas';
addon.version = '1.1.108';   -- the release workflow sets this to the release number
addon.desc    = 'Builds every set for a job from the gear you own (augments included) and exports LegacyAC XML, LuAshitacast and GearSwap.';
addon.link    = 'https://github.com/YunasXI/yunagearopt';
-- YunaGearOpt - Copyright (C) 2026 Yunas (https://github.com/YunasXI) - GPL-3.0 with an author-credit term: see LICENSE and NOTICE

-- This file (core.lua) runs under the entry, yunagearopt.lua, which sets YGO_NATIVE: on VanaCore (a VanaCore addon) and
-- on plain Ashita v4 (YGO_ASHITA too). Loaded any other way (as an Ashita addon inside VanaCore) it does nothing.
if not rawget(_G, 'YGO_NATIVE') then
    print('[YunaGearOpt] Load YunaGearOpt with /addon load yunagearopt (on VanaCore it goes in VanaCore\\addons\\vanacore\\yunagearopt)');
    return;
end

require('common');
local imgui    = require('imgui');

-- ImGui reads plain text as a printf format, so a '%' (e.g. "Haste%", "45%") turns into garbage.
-- Escape it once here for every Text call in this addon (tooltips are escaped where they're built).
do
    local raw_text, raw_colored, raw_disabled = imgui.Text, imgui.TextColored, imgui.TextDisabled;
    local function esc(t) return (tostring(t):gsub('%%', '%%%%')); end
    imgui.Text = function(t, ...) return raw_text(esc(t), ...); end
    imgui.TextColored = function(c, t, ...) return raw_colored(c, esc(t), ...); end
    if raw_disabled then imgui.TextDisabled = function(t, ...) return raw_disabled(esc(t), ...); end end
    -- Tooltips a little bigger than the text so they read easily (text arrives already %-escaped)
    local raw_tooltip = imgui.SetTooltip;
    if imgui.BeginTooltip and imgui.EndTooltip and imgui.SetWindowFontScale then
        imgui.SetTooltip = function(t)
            local opened = imgui.BeginTooltip();
            if opened == false then return; end
            imgui.SetWindowFontScale(1.05);
            raw_text(tostring(t));
            imgui.EndTooltip();
        end
    else
        imgui.SetTooltip = raw_tooltip;
    end
end
local chat     = require('chat');
local settings = require('settings');
local ffi      = require('ffi');
local d3d      = require('d3d8');

-- Item icons straight from the game files, loaded once per item id (false = no icon)
local icons = {};
local function item_icon(id)
    if id == nil or id == 0 or id == 65535 then return nil; end
    if icons[id] ~= nil then return icons[id] or nil; end
    icons[id] = false;
    pcall(function()
        local item = AshitaCore:GetResourceManager():GetItemById(id);
        if item == nil or item.Bitmap == nil or (item.ImageSize or 0) == 0 then return; end
        local ptr = ffi.new('IDirect3DTexture8*[1]');
        if ffi.C.D3DXCreateTextureFromFileInMemoryEx(d3d.get_device(), item.Bitmap, item.ImageSize, 0xFFFFFFFF, 0xFFFFFFFF, 1, 0,
                ffi.C.D3DFMT_A8R8G8B8, ffi.C.D3DPOOL_MANAGED, ffi.C.D3DX_DEFAULT, ffi.C.D3DX_DEFAULT, 0xFF000000, nil, nil, ptr) == ffi.C.S_OK then
            local tex = d3d.gc_safe_release(ffi.cast('IDirect3DTexture8*', ptr[0]));
            -- Livelier once, at load, like the icons in the game's own menus: more colour (saturation x1.35 around each
            -- pixel's brightness) and a mild brightness bump (x1.12). Darks stay dark, so nothing looks washed out.
            -- (only names defined above this function: icons, ffi - not ui / msg, which come later in the file)
            local okb, err = pcall(function()
                local w, h = 32, 32;
                local dres, desc = tex:GetLevelDesc(0);
                if dres == ffi.C.S_OK and desc ~= nil then w, h = tonumber(desc.Width), tonumber(desc.Height); end
                local res, rect = tex:LockRect(0, nil, 0);
                if res ~= ffi.C.S_OK or rect == nil then error('LockRect returned ' .. tostring(res)); end
                local bits, pitch = ffi.cast('uint8_t*', rect.pBits), tonumber(rect.Pitch);
                for yy = 0, h - 1 do
                    local row = bits + yy * pitch;
                    for xx = 0, w - 1 do
                        local px = row + xx * 4;
                        if px[3] > 0 then
                            local bl, gr, rd = px[0], px[1], px[2];
                            local l = 0.114 * bl + 0.587 * gr + 0.299 * rd;       -- the pixel's brightness
                            for c, v in ipairs({ bl, gr, rd }) do
                                local o = (l + (v - l) * 1.35) * 1.12;
                                px[c - 1] = o < 0 and 0 or (o > 255 and 255 or math.floor(o + 0.5));
                            end
                        end
                    end
                end
                tex:UnlockRect(0);
            end);
            if not okb and icons.err == nil then icons.err = tostring(err); end   -- told once in chat by draw_ui
            icons[id] = { tex = tex, ptr = tonumber(ffi.cast('uint32_t', tex)) };
        end
    end);
    return icons[id] or nil;
end

-- Header picture (images\vanacore.png), each picture loaded once (false = missing)
local logo = nil;
local function logo_texture(name)
    logo = logo or {};                                     -- one texture per image file (false = missing)
    if logo[name] ~= nil then return logo[name] or nil; end
    logo[name] = false;
    pcall(function()
        local f = io.open(addon.path .. '/images/' .. name, 'rb');
        if f == nil then return; end
        local data = f:read('*a');
        f:close();
        local ptr = ffi.new('IDirect3DTexture8*[1]');
        if ffi.C.D3DXCreateTextureFromFileInMemoryEx(d3d.get_device(), data, #data, 0xFFFFFFFF, 0xFFFFFFFF, 1, 0,
                ffi.C.D3DFMT_A8R8G8B8, ffi.C.D3DPOOL_MANAGED, ffi.C.D3DX_DEFAULT, ffi.C.D3DX_DEFAULT, 0, nil, nil, ptr) == ffi.C.S_OK then
            local tex = d3d.gc_safe_release(ffi.cast('IDirect3DTexture8*', ptr[0]));
            logo[name] = { tex = tex, ptr = tonumber(ffi.cast('uint32_t', tex)) };
        end
    end);
    return logo[name] or nil;
end

----------------------------------------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------------------------------------
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG',
               'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' };

local CONTAINERS = {
    [0] = 'Inventory', [1] = 'Mog Safe', [2] = 'Storage', [4] = 'Mog Locker', [5] = 'Mog Satchel',
    [6] = 'Mog Sack', [7] = 'Mog Case', [8] = 'Wardrobe', [9] = 'Mog Safe 2', [10] = 'Wardrobe 2',
    [11] = 'Wardrobe 3', [12] = 'Wardrobe 4', [13] = 'Wardrobe 5', [14] = 'Wardrobe 6',
    [15] = 'Wardrobe 7', [16] = 'Wardrobe 8',
};
-- Bags LegacyAC can equip from
local EQUIP_BAGS = { Inventory = true, Wardrobe = true, ['Wardrobe 2'] = true, ['Wardrobe 3'] = true, ['Wardrobe 4'] = true,
                     ['Wardrobe 5'] = true, ['Wardrobe 6'] = true, ['Wardrobe 7'] = true, ['Wardrobe 8'] = true };

-- All slots, in LegacyAC order. tag = XML tag name from the LegacyAC "XML Structure" doc.
local SLOTS = {
    { key = 'main',  label = 'Main',   mask = 0x0001, tag = 'main',  weapon = true },
    { key = 'sub',   label = 'Sub',    mask = 0x0002, tag = 'sub',   weapon = true },
    { key = 'range', label = 'Range',  mask = 0x0004, tag = 'range', ranged = true },
    { key = 'ammo',  label = 'Ammo',   mask = 0x0008, tag = 'ammo' },
    { key = 'head',  label = 'Head',   mask = 0x0010, tag = 'head' },
    { key = 'neck',  label = 'Neck',   mask = 0x0200, tag = 'neck' },
    { key = 'ear1',  label = 'Ear 1',  mask = 0x1800, tag = 'lear' },
    { key = 'ear2',  label = 'Ear 2',  mask = 0x1800, tag = 'rear' },
    { key = 'body',  label = 'Body',   mask = 0x0020, tag = 'body' },
    { key = 'hands', label = 'Hands',  mask = 0x0040, tag = 'hands' },
    { key = 'ring1', label = 'Ring 1', mask = 0x6000, tag = 'lring' },
    { key = 'ring2', label = 'Ring 2', mask = 0x6000, tag = 'rring' },
    { key = 'back',  label = 'Back',   mask = 0x8000, tag = 'back' },
    { key = 'waist', label = 'Waist',  mask = 0x0400, tag = 'waist' },
    { key = 'legs',  label = 'Legs',   mask = 0x0080, tag = 'legs' },
    { key = 'feet',  label = 'Feet',   mask = 0x0100, tag = 'feet' },
};

-- Game equipment slot ids (GetEquippedItem, lockstyle packet)
local EQUIP_ID = { main = 0, sub = 1, range = 2, ammo = 3, head = 4, body = 5, hands = 6, legs = 7, feet = 8,
                   neck = 9, waist = 10, ear1 = 11, ear2 = 12, ring1 = 13, ring2 = 14, back = 15 };
-- Lockstyle helpers (one table: the main chunk can only hold 200 local names).
-- slots = the ones that show on your character, the only ones a lockstyle uses.
local look = { job = nil, checked = 0,
               slots = { main = true, sub = true, range = true, head = true, body = true, hands = true, legs = true, feet = true } };
-- Button actions defined further down (same 200-name limit)
local actions = {};

-- Saved picks come back from the settings file as Ashita T{} tables, whose built-in functions answer for
-- missing keys: picks.range (no Range pick) returned table.range, a function, and crashed the addon.
-- Strip that down to plain tables, all the way in (job|set -> slot -> { name, where }).
function actions.plain(t)
    if type(t) ~= 'table' then return t; end
    setmetatable(t, nil);
    for _, v in pairs(t) do actions.plain(v); end
    return t;
end

-- Weapon skills (FFXI skill ids)
local TWO_HANDED = { [4] = true, [6] = true, [7] = true, [8] = true, [10] = true, [12] = true };
local SKILL_H2H, INSTRUMENTS = 1, { [41] = true, [42] = true };
local SKILL_NAMES = { [1] = 'Hand-to-Hand', [2] = 'Dagger', [3] = 'Sword', [4] = 'Great Sword', [5] = 'Axe', [6] = 'Great Axe',
    [7] = 'Scythe', [8] = 'Polearm', [9] = 'Katana', [10] = 'Great Katana', [11] = 'Club', [12] = 'Staff',
    [25] = 'Archery', [26] = 'Marksmanship', [27] = 'Throwing' };
local SKILL_ORDER = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 25, 26, 27 };
local SKILL_IDS = { Archery = 25, Marksmanship = 26, Throwing = 27 };

local STOP_WORDS = {
    'latent effect', 'set:', 'unity ranking', 'pet:', 'avatar:', 'automaton:', 'wyvern:', 'luopan:',
    'night:', 'daytime:', 'dynamis', 'aftermath', 'occasionally', 'additional effect', 'enchantment',
    'weather:', 'campaign', 'besieged', 'assault:', 'salvage', 'abyssea:', 'reives:',
    'when ', 'during ', 'vs. ', 'in areas outside',
    -- Zone-only effects
    'lumoria', 'al\'taieu', 'temenos', 'apollyon', 'limbus', 'nyzul', 'einherjar', 'voidwatch',
    'walk of echoes', 'sortie', 'odyssey', 'escha', 'reisenjima', 'ambuscade',
};

local DW_MODES = { 'AUTO', 'ON', 'OFF' };

-- Minimal theme: near-black neutrals, white hairlines, and gold only where it matters (title, selection, exports, BiS)
local C = {
    -- Navy panels and a periwinkle accent (VanaCore's settings look). "gold" is the UI accent name the code uses;
    -- the Best in Slot gold is C.bis.
    bg       = { 0.086, 0.098, 0.145, 1.00 },
    side     = { 0.067, 0.078, 0.118, 1.00 },
    card     = { 0.125, 0.145, 0.222, 1.00 },   -- a deep navy, a little lighter than the panel
    frame    = { 0.176, 0.196, 0.271, 1.00 },
    frame_hi = { 0.220, 0.243, 0.333, 1.00 },
    border   = { 0.560, 0.620, 1.000, 0.12 },
    line     = { 0.700, 0.750, 1.000, 0.08 },
    gold     = { 0.490, 0.557, 1.000, 1.00 },
    gold_dim = { 0.600, 0.650, 1.000, 0.80 },
    gold_bg  = { 0.420, 0.490, 0.960, 0.95 },
    bis      = { 0.940, 0.770, 0.420, 1.00 },
    text     = { 0.910, 0.922, 0.957, 1.00 },
    muted    = { 0.545, 0.576, 0.667, 1.00 },
    aug      = { 0.720, 0.560, 1.000, 1.00 },
    green    = { 0.450, 0.900, 0.600, 1.00 },
    red      = { 1.000, 0.450, 0.450, 1.00 },
    dark     = { 0.060, 0.060, 0.070, 1.00 },
    wave2    = { 0.550, 0.880, 1.000, 1.00 },   -- the letters' colour wave runs gold -> wave2 (periwinkle -> ice blue)
    popup    = { 0.075, 0.079, 0.092, 0.99 },
    round    = 8,
};

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------
local defaults = T{ ignore_level = false, dw_mode = 1, weapons = true, compact = false, hide_notice = false, xml_phalanx = '', excluded = T{},
                    picks = T{},     -- your slot picks per 'JOB|set', kept between sessions
                    set_removed = T{}, set_added = T{},   -- sets you took out of / put into a job: JOB -> { set id, ... }
                    weapon_mode = 1,     -- 1 = weapons swap, but the dual-wield pair (or nothing) with /NIN or /DNC
                    cure_lead = 1.5,     -- PLD late Cure (XML): Cure set on this many seconds before the cast lands
                    ui_scale = 1.0,      -- Window scale (bottom bar, /ygo scale, Ctrl + wheel): 0.8 - 3.0, as fits the screen
                    mini_logo = false,   -- minimised to the floating logo
                    macros = T{},        -- macro book / page per job: JOB -> { book, page }
                    ammo_swap = T{},     -- "Swap ammo" per job: JOB -> true / false (unset = the job's default)
                    weapon_swap = T{} }; -- "Swap weapons" per job: JOB -> true / false (unset = on)
local s = settings.load(defaults);
s.picks = actions.plain(s.picks or {});
s.set_removed = actions.plain(s.set_removed or {});
s.set_added = actions.plain(s.set_added or {});
s.macros = actions.plain(s.macros or {});
s.ammo_swap = actions.plain(s.ammo_swap or {});
s.weapon_swap = actions.plain(s.weapon_swap or {});

-- Weapons are always swapped, except while subbing NIN or DNC: then the job's dual-wield pair (picked in the
-- "/NIN and /DNC weapons" row) goes on instead, or the weapons are left alone if none is picked.
-- (weapon_mode 1 = this behaviour; the old AUTO / ON / OFF choice and "Swap weapons" checkbox are gone.)
function actions.fix_weapon_mode()
    s.weapon_mode, s.weapons = 1, true;
end
actions.fix_weapon_mode();

local S, data, AUG = nil, nil, {};
local BIS_REF = {};   -- bis.lua: curated Best in Slot sets per job
local SERVER = {};    -- server_stats.lua: real base stats per item id from the CatsEyeXI server

-- Crafting / gathering gear (Weaver's / Tanner's cuffs, smocks, aprons, synergy gear...) never belongs in a combat set.
-- Names need the possessive ("Miner's") so real gear such as Minerva's Ring is never caught by mistake.
local CRAFT_NAMES = { "^weaver's", "^tanner's", "^boneworker's", "^smithy's", "^goldsmith's", "^alchemist's", "^carpenter's",
                      "^culinarian's", "^chef's", "^fisherman's", "^angler's", "^digger's", "^miner's", "^craftsman's", "^artisan's" };
local CRAFT_WORDS = { 'craft', 'woodworking', 'smithing', 'alchemy', 'cooking', 'fishing', 'synthesis', 'synergy', 'digging' };
local function is_craft_gear(name, desc)
    local n = (name or ''):lower();
    for _, pat in ipairs(CRAFT_NAMES) do if n:find(pat) then return true; end end
    if n:find('smock', 1, true) or n:find('apron', 1, true) or n:find('synergy', 1, true) then return true; end
    local text = ((desc or '') .. ' ' .. n):lower();
    for _, w in ipairs(CRAFT_WORDS) do if text:find(w, 1, true) then return true; end end
    return false;
end
local owned, base_cache = {}, {};

local ui = {
    open = { false }, job = 1, set_idx = 1, sets = {}, desc = nil,
    result = nil, total = 0, full = {}, ctx = '',
    pins = s.picks, show_bis = false, dirty = true, last_scan = '--:--', augmented = 0,
    data_excl = {}, overrides = {}, job_restrict = {}, set_restrict = {}, stat_remove = {}, stat_fix = {},
};

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------
local function msg(text)
    print(chat.header(addon.name):append(chat.message(text)));
end

local function base_path()
    return (addon.path:gsub('[\\/]+$', '')) .. '\\';
end

local function fmt_num(v)
    if math.abs(v - math.floor(v + 0.5)) < 0.05 then return string.format('%+d', math.floor(v + 0.5)); end
    return string.format('%+.1f', v);
end

local function label_of(k) return (S and S.LABELS[k]) or k; end

local function in_list(list, value)
    for _, v in ipairs(list or {}) do if v == value then return true; end end
    return false;
end

-- Body pieces that also take up other slots (data.lua: covers). Matched without punctuation, so
-- "Rambler's Cloak" and "Ramblers Cloak" are the same piece.
local function cover_key(n)
    return ((n or ''):lower():gsub('[^%w%+]', ''));
end

-- Slots a set leaves covered (Kupo Suit -> legs). The exports write them as 'displaced' / empty so the
-- profile never equips something there, which would knock the suit off and start a swap loop.
local function covered_slots(assign)
    local out = {};
    for _, c in pairs(assign or {}) do
        for _, slot in ipairs((ui.covers or {})[cover_key(c.item.name)] or {}) do out[slot] = true; end
    end
    return out;
end

local function load_data()
    local okS, st = pcall(dofile, base_path() .. 'stats.lua');
    if not okS or type(st) ~= 'table' then msg('Could not load stats.lua: ' .. tostring(st)); return false; end
    local ok, d = pcall(dofile, base_path() .. 'data.lua');
    if not ok or type(d) ~= 'table' then msg('Could not load data.lua: ' .. tostring(d)); return false; end
    local ok2, a = pcall(dofile, base_path() .. 'augments.lua');
    if not ok2 or type(a) ~= 'table' then msg('Could not load augments.lua: ' .. tostring(a)); return false; end
    S, data, AUG = st, d, a;
    local okB, b = pcall(dofile, base_path() .. 'bis.lua');
    BIS_REF = (okB and type(b) == 'table') and b or {};
    local okV, v = pcall(dofile, base_path() .. 'server_stats.lua');
    SERVER = (okV and type(v) == 'table') and v or {};
    for _, sets in pairs(BIS_REF) do                       -- crafting gear is never a BiS piece
        for _, slots in pairs(sets) do
            for slot, v in pairs(slots) do
                local names = type(v) == 'table' and v or { v };
                for _, n in ipairs(names) do
                    if is_craft_gear(n, '') then slots[slot] = nil; break; end
                end
            end
        end
    end
    ui.data_excl, ui.overrides = {}, {};
    for _, name in ipairs(d.exclude or {}) do ui.data_excl[name:lower()] = true; end
    for name, stats in pairs(d.overrides or {}) do ui.overrides[name:lower()] = stats; end
    ui.job_restrict, ui.set_restrict = {}, {};
    for name, jobs in pairs(d.job_restrict or {}) do ui.job_restrict[name:lower()] = jobs; end
    -- Adept pieces count only for the job whose augment they carry
    for name, a in pairs(d.adept_augments or {}) do
        if a.job and ui.job_restrict[name:lower()] == nil then ui.job_restrict[name:lower()] = { a.job }; end
    end
    for name, sets in pairs(d.set_restrict or {}) do ui.set_restrict[name:lower()] = sets; end
    ui.stat_fix = {};
    for name, fix in pairs(d.stat_fix or {}) do ui.stat_fix[name:lower()] = fix; end
    -- Mage jobs get the weapon-lock set (the DW set, shown as "Melee weapons (/tp toggle)")
    for abbr in pairs(d.tp_lock_jobs or {}) do
        local list = (d.jobs or {})[abbr];
        local has = false;
        for _, id in ipairs(list or {}) do if id == 'DW' then has = true; end end
        if list and not has then table.insert(list, 'DW'); end
    end
    -- Every job gets the Treasure Hunter set (/th): with no TH piece you can wear it stays empty and isn't exported
    for _, list in pairs(d.jobs or {}) do
        local has = false;
        for _, id in ipairs(list) do if id == 'TH' then has = true; end end
        if not has then table.insert(list, 'TH'); end
        local hd = false;                                            -- (and the Doom set: the Purifying Charm while Doomed)
        for _, id in ipairs(list) do if id == 'Doom' then hd = true; end end
        if not hd then table.insert(list, 'Doom'); end
    end
    ui.stat_remove = {};
    for name, keys in pairs(d.stat_remove or {}) do ui.stat_remove[name:lower()] = keys; end
    ui.covers = {};
    for name, slots in pairs(d.covers or {}) do ui.covers[cover_key(name)] = slots; end
    ui.no_stack = nil;                                         -- rebuilt from d.no_stack on first use
    ui.dirty = true;
    return true;
end

local function player_call(fn, default)
    local ok, v = pcall(function() return fn(AshitaCore:GetMemoryManager():GetPlayer()); end);
    if ok and v ~= nil then return v; end
    return default;
end

local function job_level(job_id)
    local lv = player_call(function(p) return p:GetJobLevel(job_id); end, 99);
    lv = type(lv) == 'number' and lv or 99;
    if actions.lvl_force then lv = actions.lvl_force; end           -- (exports with level sync gear: worked out at level 75)
    if actions.lvl_cap and lv > actions.lvl_cap then lv = actions.lvl_cap; end   -- (level sync sets: worked out at a lower level)
    return lv;
end

local function main_job()
    local j = player_call(function(p) return p:GetMainJob(); end, 1);
    return (j >= 1 and j <= #JOBS) and j or 1;
end

local function sub_job()
    local j = player_call(function(p) return p:GetSubJob(); end, 0);
    return (j >= 1 and j <= #JOBS) and j or 0;
end

local function player_name()
    local ok, n = pcall(function() return AshitaCore:GetMemoryManager():GetParty():GetMemberName(0); end);
    return (ok and n and n ~= '') and n or 'Player';
end

local function dw_active(job_id)
    -- Only jobs with one-handed melee weapons can dual wield: MNK / PUP (hand-to-hand), SAM, DRG, DRK (two-handed only)
    -- get nothing from Dual Wield, whatever the subjob (no Suppanomimi / Shukuyu Ring for them)
    do
        local one = { Axe = true, Sword = true, Dagger = true, Club = true, Katana = true };
        local ok = false;
        for _, w in ipairs((data.job_weapons or {})[JOBS[job_id]] or {}) do if one[w] then ok = true; end end
        if not ok then return false; end
    end
    if s.dw_mode == 2 then return true; end
    if s.dw_mode == 3 then return false; end
    if in_list(data.dual_wield_jobs, JOBS[job_id]) then return true; end
    if job_id == main_job() then
        local sj = sub_job();
        return sj > 0 and in_list(data.dual_wield_jobs, JOBS[sj]);
    end
    return false;
end

----------------------------------------------------------------------------------------------------
-- Base stats from the item description (CatsEyeXI's own DATs, as loaded by the launcher)
----------------------------------------------------------------------------------------------------
local ZONE_WORDS = { 'lumoria', 'al\'taieu', 'temenos', 'apollyon', 'limbus', 'nyzul', 'einherjar', 'voidwatch',
                     'walk of echoes', 'sortie', 'odyssey', 'escha', 'reisenjima', 'ambuscade', 'dynamis', 'abyssea',
                     'salvage', 'assault', 'besieged', 'campaign' };

local function parse_stats(desc)
    local stats = {};
    if desc == nil or desc == '' then return stats; end
    local text = desc:gsub('[\r\n]', ' '):lower();
    -- Hyphenated stat names ("Hand-to-Hand skill +9", "H-to-H"): the stat reader below stops at a hyphen
    text = text:gsub('hand%-to%-hand', 'hand to hand'):gsub('h%-to%-h', 'hand to hand');

    -- Stats followed by a zone condition ("Double Attack+2% while in Lumoria") don't count
    for _, z in ipairs(ZONE_WORDS) do
        local zp = z:gsub('(%W)', '%%%1');
        text = text:gsub('[%a"%.][%a%s"%.]-%s*[%+%-]%d+%%?%s*,?%s*while in ' .. zp, ' ');
        text = text:gsub('[%a"%.][%a%s"%.]-%s*[%+%-]%d+%%?%s*,?%s*in ' .. zp, ' ');
    end

    -- Everything after a conditional keyword (latent, set bonus, pet, zone, ...) doesn't count
    local cut = #text + 1;
    for _, word in ipairs(STOP_WORDS) do
        local p = text:find(word, 1, true);
        if p and p < cut then cut = p; end
    end
    text = text:sub(1, cut - 1);
    -- Any other "Label:" is a condition too ("Paralysis: Accuracy+20", "Dusk to dawn: ..."): only DEF / DMG / Delay are
    -- stats written with a colon. Everything from such a label on doesn't count.
    do
        local from = 1;
        while true do
            local p = text:find(':', from, true);
            if p == nil then break; end
            local word = text:sub(1, p - 1):match('([%a%.]+)%s*$');
            if word ~= 'def' and word ~= 'dmg' and word ~= 'delay' then
                local head = text:sub(1, p - 1):match('^(.-)[%a%.%s]*$') or '';
                text = head;
                break;
            end
            from = p + 1;
        end
    end

    local function add(k, v) stats[k] = (stats[k] or 0) + v; end

    local def = text:match('def:%s*(%d+)');
    if def then add('def', tonumber(def)); end
    for n in text:gmatch('spell interruption rate down%s*(%d+)') do add('sird', tonumber(n)); end
    for chunk, val in text:gmatch('([%a"%.][%a%s"%.]-)%s*([%+%-]%d+)') do
        local key = S.normalize(chunk);
        local n = tonumber((val:gsub('^%+', '')));
        if key and n then
            if S.ABS[key] then n = math.abs(n); end
            add(key, n);
        end
    end
    if stats.refresh == nil and text:find('adds "refresh" effect', 1, true) then add('refresh', 1); end
    if stats.regain == nil and text:find('adds "regain" effect', 1, true) then add('regain', 1); end
    if stats.regen == nil and text:find('adds "regen" effect', 1, true) then add('regen', 1); end
    for _, k in ipairs({ 'sublimation', 'berserk', 'warcry', 'aggressor', 'meditate', 'boost' }) do
        if stats[k] == nil and (text:find('enhances "' .. k .. '" effect', 1, true) or text:find('augments "' .. k .. '"', 1, true)) then
            add(k, 1);
        end
    end
    return stats;
end

----------------------------------------------------------------------------------------------------
-- Augments: read from each item, decoded with the server table + the client's augment list
----------------------------------------------------------------------------------------------------
local function byte_reader(item)
    local e = item.Extra;
    if e == nil then return nil; end
    local t = type(e);
    if t == 'string' then return function(i) return e:byte(i + 1) or 0; end; end
    if t == 'table' then return function(i) return tonumber(e[i + 1]) or 0; end; end
    return function(i)
        local ok, v = pcall(function() return e[i]; end);
        return (ok and tonumber(v)) or 0;
    end;
end

local function decode_augments(rd)
    local stats, unknown = {}, {};
    if rd == nil then return stats, unknown, false; end
    local kind, sub = rd(0), rd(1);
    if bit.band(kind, 0x02) == 0 then return stats, unknown, false; end
    if bit.band(sub, 0x08 + 0x10 + 0x20 + 0x80) ~= 0 then return stats, unknown, false; end
    local count = bit.band(sub, 0x40) ~= 0 and 4 or 5;
    local any = false;
    for k = 0, count - 1 do
        local raw = rd(2 + k * 2) + rd(3 + k * 2) * 256;
        local id, v = bit.band(raw, 0x7FF), bit.rshift(raw, 11);
        if id ~= 0 then
            any = true;
            local defs = AUG[id];
            if defs then
                for _, d in ipairs(defs) do
                    local key, a, b, c, src = d[1], d[2], d[3], d[4], d[5];
                    local val;
                    if src == 'w' then
                        val = (v + a) * b;
                    else
                        val = (a > 0 and a + v or a - v) * math.max(b, 1) / c;
                    end
                    if S.ABS[key] then val = math.abs(val); end
                    stats[key] = (stats[key] or 0) + val;
                end
            else
                table.insert(unknown, id);
            end
        end
    end
    return stats, unknown, any;
end

----------------------------------------------------------------------------------------------------
-- Scanning
----------------------------------------------------------------------------------------------------
-- Job ability effects ("Enhances Berserk") are often scripted on the server rather than stored as a stat,
-- so for these the description is still read when the server data has nothing.
local SCRIPTED = { 'berserk', 'warcry', 'aggressor', 'meditate', 'boost', 'sublimation', 'roll', 'rolldur', 'rolldelay', 'rollaoe', 'regain' };

-- Base stats for an item: overrides > server stats (server_stats.lua) > parsed description,
-- then stat_fix / stat_remove from data.lua
local function compute_base(id, name, desc)
    local lname = name:lower();
    local base = ui.overrides[lname];
    if base == nil then
        base = base_cache[id];
        if base == nil then
            local server = SERVER[id];
            if server then
                base = {};
                for k, v in pairs(server) do base[k] = v; end
                local parsed = parse_stats(desc);
                for _, k in ipairs(SCRIPTED) do
                    if base[k] == nil and parsed[k] ~= nil then base[k] = parsed[k]; end
                end
            else
                base = parse_stats(desc);
            end
            base_cache[id] = base;
        end
    end
    local fix = ui.stat_fix[lname];
    if fix then
        local fixed = {};
        for k, v in pairs(base) do fixed[k] = v; end
        for k, v in pairs(fix) do fixed[k] = v; end
        base = fixed;
    end
    local remove = ui.stat_remove[lname];
    if remove then
        local trimmed = {};
        for k, v in pairs(base) do trimmed[k] = v; end
        for _, k in ipairs(remove) do trimmed[k] = nil; end
        base = trimmed;
    end
    return base;
end

local function scan()
    owned, ui.augmented = {}, 0;
    actions.craft_owned = {};
    local ok, err = pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        local res = AshitaCore:GetResourceManager();
        for cid, cname in pairs(CONTAINERS) do
            local max = inv:GetContainerCountMax(cid) or 0;
            for i = 0, max do
                local it = inv:GetContainerItem(cid, i);
                if it ~= nil and it.Id ~= 0 and it.Id ~= 65535 then
                    local r = res:GetItemById(it.Id);
                    if r ~= nil and r.Slots ~= nil and r.Slots ~= 0 then
                        local name = r.Name[1] or '';
                        local desc = r.Description and r.Description[1] or '';
                      -- (gear with its own stat entry in data.lua is never craft gear: Chocobo Shirt mentions digging)
                      if ui.stat_fix[name:lower()] or not is_craft_gear(name, desc) then
                        local base = compute_base(it.Id, name, desc);
                        local rd = byte_reader(it);
                        local aug, unknown, augmented = decode_augments(rd);
                        local stats = {};
                        for k, v in pairs(base) do stats[k] = v; end
                        for k, v in pairs(aug) do stats[k] = (stats[k] or 0) + v; end
                        if augmented then ui.augmented = ui.augmented + 1; end
                        table.insert(owned, {
                            id = it.Id, name = name, where = cname, desc = desc, rd = rd,
                            slots = r.Slots, jobs = r.Jobs or 0, level = r.Level or 0,
                            skill = r.Skill or 0, shield = r.ShieldSize or 0,
                            base = base, aug = aug, unknown = unknown, augmented = augmented, stats = stats,
                        });
                      else                                       -- (crafting gear: only the Crafting set uses it)
                        table.insert(actions.craft_owned, {
                            id = it.Id, name = name, where = cname, desc = desc, slots = r.Slots, jobs = r.Jobs or 0,
                            level = r.Level or 0, skill = r.Skill or 0, shield = r.ShieldSize or 0,
                            base = {}, aug = {}, unknown = {}, augmented = false, stats = {}, craft = true,
                        });
                      end
                    end
                end
            end
        end
    end);
    if not ok then msg('Scan error: ' .. tostring(err)); end
    ui.last_scan = os.date('%H:%M:%S');
    ui.dirty = true;
    return #owned;
end

----------------------------------------------------------------------------------------------------
-- Best in Slot database: every piece of equipment in the game data (CatsEyeXI DATs), base stats only.
-- Built a slice per frame so the game never stutters.
----------------------------------------------------------------------------------------------------
local bis = { pool = {}, next_id = 1, done = false, cache = {} };
local BIS_LAST_ID, BIS_PER_FRAME = 65534, 2500;

-- "Combatant's Torque" == "Combatant Torque", "Cerb. Mantle +1" == "cerb mantle +1"
local function name_key(n)
    return (n or ''):lower():gsub("'s%f[%W]", ''):gsub('[^%w%+]', '');
end

-- data.lua no_stack: "Brutal Earring" and "Brutal Earring +1" share one family key; nil for every other item
function actions.stack_family(name)
    if ui.no_stack == nil then
        ui.no_stack = {};
        for _, n in ipairs((data and data.no_stack) or {}) do ui.no_stack[name_key(n)] = true; end
    end
    local base = name_key(((name or ''):gsub('%s*%+%d+$', '')));
    return ui.no_stack[base] and base or nil;
end

-- Only items you've provided can be BiS: your XML reference sets (bis.lua), the preferred / fixed /
-- Summit items in data.lua, and whatever you own. Retail items in the game files are never used.
local bis_allowed = nil;
local function build_bis_allowed()
    local set = {};
    local function add(n)
        if type(n) == 'table' then for _, x in ipairs(n) do add(x); end return; end
        if type(n) == 'string' and n ~= '' then set[name_key(n)] = true; end
    end
    for _, sets in pairs(BIS_REF or {}) do
        for _, slots in pairs(sets) do for _, n in pairs(slots) do add(n); end end
    end
    for _, rule in ipairs(data.preferred or {}) do for _, n in ipairs(rule.items or {}) do add(n); end end
    for _, fam in pairs(data.summit or {}) do for _, n in pairs(fam) do add(n); end end
    for _, def in pairs(data.sets or {}) do
        for _, n in pairs(def.fixed or {}) do add(n); end
        for _, fx in pairs(def.fixed_by_job or {}) do for _, n in pairs(fx) do add(n); end end
    end
    for _, n in ipairs(data.bis_extra or {}) do add(n); end
    for n in pairs(data.adept_augments or {}) do add(n); end
    for n in pairs(data.max_augments or {}) do add(n); end            -- Artifact +1 / Relic +1
    for _, list in pairs(data.keep_range or {}) do add(list); end      -- Gjallarhorn
    for _, list in pairs(data.keep_ammo or {}) do add(list); end       -- Yoru Shuriken
    return set;
end

-- Full augment for a piece, looked up by name: Adept (data.adept_augments) and Artifact +1 / Relic +1
-- (data.max_augments). Used for the Best in Slot list only.
local adept_by_key = nil;
local function adept_augment(name)
    if adept_by_key == nil then
        adept_by_key = {};
        for n, a in pairs(data.max_augments or {}) do adept_by_key[name_key(n)] = a.stats; end
        for n, a in pairs(data.adept_augments or {}) do adept_by_key[name_key(n)] = a.stats; end
    end
    return adept_by_key[name_key(name)];
end

local function bis_step()
    if bis.done or data == nil then return; end
    bis_allowed = bis_allowed or build_bis_allowed();
    local res = AshitaCore:GetResourceManager();
    local max_level = data.bis_level or 75;
    local last = math.min(bis.next_id + BIS_PER_FRAME - 1, BIS_LAST_ID);
    for id = bis.next_id, last do
        local ok, r = pcall(function() return res:GetItemById(id); end);
        if ok and r ~= nil and r.Slots ~= nil and r.Slots ~= 0 and (r.Level or 0) <= max_level then
            local name = r.Name and r.Name[1] or '';
            local desc = r.Description and r.Description[1] or '';
            if name ~= '' and name ~= '.' and bis_allowed[name_key(name)] and not is_craft_gear(name, desc) then
                local base = compute_base(id, name, desc);
                -- Adept Reforging pieces are rated with their full (Tier 3) augment
                local aug = adept_augment(name) or {};
                local stats = {};
                for k, v in pairs(base) do stats[k] = v; end
                for k, v in pairs(aug) do stats[k] = (stats[k] or 0) + v; end
                if next(stats) ~= nil then
                    table.insert(bis.pool, {
                        id = id, name = name, where = 'BiS', desc = desc,
                        slots = r.Slots, jobs = r.Jobs or 0, level = r.Level or 0,
                        skill = r.Skill or 0, shield = r.ShieldSize or 0,
                        base = base, aug = aug, unknown = {}, augmented = next(aug) ~= nil, stats = stats,
                    });
                end
            end
        end
    end
    bis.next_id = last + 1;
    if bis.next_id > BIS_LAST_ID then bis.done = true; ui.dirty = true; end
end

local function bis_reset()
    bis.pool, bis.next_id, bis.done, bis.cache = {}, 1, false, {};
    bis_allowed, adept_by_key = nil, nil;
end

----------------------------------------------------------------------------------------------------
-- Set descriptors per job
----------------------------------------------------------------------------------------------------
local function ws_weights(ws)
    local w, hits, kind = {}, ws.hits or 1, ws.kind or 'physical';
    local function add(k, v) w[k] = (w[k] or 0) + v; end
    for stat, m in pairs(ws.mods or {}) do add(stat, m * 2.0); end
    if kind == 'physical' then
        add('str', 0.5); add('att', 1.0); add('acc', 0.8); add('wsacc', 0.8); add('combatskill', 0.7);
        add('wsd', hits == 1 and 10 or 6); add('da', 4); add('ta', 6); add('qa', 7); add('tpb', 0.02);
    elseif kind == 'ranged' then
        add('agi', 0.5); add('ratt', 1.0); add('racc', 0.8); add('wsacc', 0.8);
        add('wsd', hits == 1 and 10 or 6); add('tpb', 0.02);
    elseif kind == 'hybrid' then
        add('str', 0.3); add('att', 0.6); add('acc', 0.6); add('combatskill', 0.5); add('mab', 5); add('macc', 0.5);
        add('wsd', 8); add('tpb', 0.02);
    else
        add('mab', 7); add('macc', 0.6); add('wsd', 9); add('tpb', 0.02);
    end
    if ws.crit then add('crit', 7); add('critdmg', 5); add('dex', 0.5); end
    add('ctp', 0.5); add('scb', 1);
    return w;
end

local function xml_set_name(name)
    return (name:gsub("[^%w_]", ''));
end

-- BST: the jug pets you own for this job (ammo-slot items only BST can use), highest level first
function actions.owned_jugs(job_id)
    if s.jug_pick == false then return {}; end                      -- ("Pick my jug" off: your macros pick the jug)
    local list, seen, lvl = {}, {}, job_level(job_id);
    for _, it in ipairs(owned) do
        if bit.band(it.slots, 0x0008) ~= 0 and it.jobs == bit.lshift(1, job_id) and not seen[it.name]
            and (s.ignore_level or it.level <= lvl) then
            seen[it.name] = true;
            table.insert(list, it);
        end
    end
    -- (a jug picked from the full list that is not in your bags yet still goes in the file: it works once you have it)
    for _, w in ipairs({ 'cb', 'bl' }) do
        local j = actions.jug_info(s['jug_' .. w]);
        if j and not seen[j[1]] and (s.ignore_level or j[2] <= lvl) and not (w == 'cb' and actions.jug_skip(j[1])) then
            seen[j[1]] = true;
            table.insert(list, { name = j[1], level = j[2] });
        end
    end
    table.sort(list, function(a, b) if a.level ~= b.level then return a.level > b.level; end return a.name < b.name; end);
    local names = {};
    for _, it in ipairs(list) do table.insert(names, it.name); end
    return names;
end

-- BST: Sun Water / Fun Dip (data.jug_exclude): Call Beast never uses them, Bestial Loyalty can (it keeps the jug)
function actions.jug_skip(name)
    return in_list(data.jug_exclude or {}, name);
end
-- BST: { item, level, pet } for a jug name (data.jugs), or nil
function actions.jug_info(name)
    if type(name) ~= 'string' then return nil; end
    for _, j in ipairs(data.jugs or {}) do if j[1] == name then return j; end end
    return nil;
end
-- BST: "Sun Water - Amigo Sabotender"
function actions.jug_label(name)
    local j = actions.jug_info(name);
    return (j and j[3]) and (name .. ' - ' .. j[3]) or tostring(name);
end
-- BST: the jugs to pick from for Call Beast ('cb') / Bestial Loyalty ('bl'): yours first, then every other
-- CatsEyeXI jug up to your level. { name, have }
function actions.jug_options(which, job_id)
    local out, seen, lvl = {}, {}, job_level(job_id);
    for _, n in ipairs(actions.owned_jugs(job_id)) do
        if not (which == 'cb' and actions.jug_skip(n)) then
            local have = false;
            for _, it in ipairs(owned) do if it.name == n then have = true; break; end end
            if have then seen[n] = true; table.insert(out, { name = n, have = true }); end
        end
    end
    local rest = {};
    for _, j in ipairs(data.jugs or {}) do
        if not seen[j[1]] and (s.ignore_level or j[2] <= lvl) and not (which == 'cb' and actions.jug_skip(j[1])) then
            table.insert(rest, j);
        end
    end
    table.sort(rest, function(a, b) if a[2] ~= b[2] then return a[2] > b[2]; end return a[1] < b[1]; end);
    for _, j in ipairs(rest) do table.insert(out, { name = j[1], have = false }); end
    return out;
end
-- BST: the jug dropdown (jugs window and the Call Beast / Bestial Loyalty set page)
function actions.jug_combo(id, which, job_id, width)
    local jugs = actions.owned_jugs(job_id);
    local i = actions.jug_idx(which, jugs);
    local cur = jugs[i] and actions.jug_label(jugs[i]) or 'none';
    imgui.PushItemWidth(width);
    if imgui.BeginCombo(id, cur) then
        for _, o in ipairs(actions.jug_options(which, job_id)) do
            local label = actions.jug_label(o.name) .. (o.have and '' or '   (not in bags)');
            if not o.have then imgui.PushStyleColor(ImGuiCol_Text, C.muted); end
            if imgui.Selectable(label .. '##' .. o.name, o.name == jugs[i]) then
                s['jug_' .. which] = o.name; pcall(settings.save); ui.dirty = true;
            end
            if not o.have then imgui.PopStyleColor(1); end
        end
        imgui.EndCombo();
    end
    imgui.PopItemWidth();
end

-- BST Reward: the best pet food you own and can use (data.pet_foods, best first)
function actions.best_pet_food(job_id)
    local lvl = job_level(job_id);
    for _, n in ipairs(data.pet_foods or {}) do
        for _, it in ipairs(owned) do
            if name_key(it.name) == name_key(n) and (s.ignore_level or it.level <= lvl) then return it.name; end
        end
    end
    return nil;
end

-- BST: the jug Call Beast ('cb') / Bestial Loyalty ('bl') puts on: the one you picked (s.jug_cb / s.jug_bl), else your best
function actions.jug_idx(which, jugs)
    local want = s['jug_' .. which];
    for i, n in ipairs(jugs) do if n == want and not (which == 'cb' and actions.jug_skip(n)) then return i; end end
    for i, n in ipairs(jugs) do if not actions.jug_skip(n) then return i; end end
    return (which == 'cb') and 0 or 1;                                 -- (Call Beast: nothing, never a precious jug)
end
-- The jugs Call Beast never uses, as a Lua table literal for the exports ({ ['Sun Water'] = true, ... })
function actions.jug_skip_literal()
    local parts = {};
    for _, n in ipairs(data.jug_exclude or {}) do table.insert(parts, string.format('[%q] = true', n)); end
    return '{ ' .. table.concat(parts, ', ') .. ' }';
end

-- The jug list as a Lua table literal for the exports
function actions.jug_literal(jugs)
    local parts = {};
    for _, n in ipairs(jugs) do table.insert(parts, string.format('%q', n)); end
    return '{ ' .. table.concat(parts, ', ') .. ' }';
end

-- Weaponskills that wear another set of the job (data.ws_to_set): { id, name, set } when the export has that set
function actions.ws_moved(abbr, have)
    local out = {};
    for name, set in pairs((data.ws_to_set or {})[abbr] or {}) do
        for _, ws in ipairs(data.weaponskills or {}) do
            if ws.name == name and have[set] then table.insert(out, { id = ws.id, name = name, set = set }); end
        end
    end
    return out;
end

-- Cancel the Copy Image buff (Utsusemi shadows: 1, 2, 3, 4+) that is on you, with the game's status-cancel packet
-- (0xF1, as Ashita's debuff addon does). Used by XML exports so Utsusemi: Ichi can replace Ni's shadows.
function actions.cancel_shadows()
    pcall(function()
        local want = { [66] = true, [444] = true, [445] = true, [446] = true };
        local buffs = AshitaCore:GetMemoryManager():GetPlayer():GetBuffs();
        for _, id in pairs(buffs or {}) do
            if want[id] then
                AshitaCore:GetPacketManager():AddOutgoingPacket(0xF1,
                    { 0xF1, 0x04, 0x00, 0x00, bit.band(id, 0xFF), bit.rshift(id, 8), 0x00, 0x00 });
                want[id] = nil;
            end
        end
    end);
end

-- Is LegacyAC running? Ashita's plugin manager says so; VanaCore runs LegacyAC itself and doesn't report it there,
-- so under VanaCore it counts as loaded (a /la command without LegacyAC simply does nothing).
function actions.legacyac_loaded()
    local ok, loaded = pcall(function() return AshitaCore:GetPluginManager():IsLoaded('LegacyAC'); end);
    if ok and loaded then return true; end
    return (addon.path or ''):lower():find('vanacore', 1, true) ~= nil;
end

-- Late Cure (LegacyAC XML): the Cure spells and their cast time in seconds (from the game's spell data; 2 s if unknown,
-- which only makes the swap come a little earlier)
actions.CURES = { 'Cure', 'Cure II', 'Cure III', 'Cure IV', 'Cure V', 'Cure VI' };
function actions.cure_cast_time(name)
    local ok, r = pcall(function() return AshitaCore:GetResourceManager():GetSpellByName(name, 0); end);
    if ok and r ~= nil and r.CastTime ~= nil and r.CastTime > 0 then return r.CastTime / 4; end
    return 2.0;
end

-- /ygo latecure <cast seconds>: sent by the XML when a Cure starts. /la set Cure <n> holds the set n whole seconds,
-- so the swap is timed for the hold to end 0.25 s after the Cure lands: your normal gear comes straight back.
-- s.cure_lead (about how early the Cure set goes on) picks n: rounded to whole seconds, at least 1.
function actions.late_cure_start(cast, wflag)
    cast = tonumber(cast);
    if cast == nil then return; end
    -- the Cure set's weapons (Cure_Weapons) too, unless you sub NIN / DNC (then your dual-wield weapons stay)
    local sj = JOBS[sub_job() or 0];
    ui.late_cure_w = wflag == 'w' and sj ~= 'NIN' and sj ~= 'DNC';
    local hold = math.max(1, math.floor((tonumber(s.cure_lead) or 1.5) + 0.75));
    ui.late_cure_hold = hold;
    ui.late_cure_at = os.clock() + math.max(0, cast - (hold - 0.25));
end

function actions.late_cure_tick()
    if ui.late_cure_at and os.clock() >= ui.late_cure_at then
        ui.late_cure_at = nil;
        AshitaCore:GetChatManager():QueueCommand(1, string.format('/la set Cure %d', ui.late_cure_hold or 1));
        if ui.late_cure_w then
            AshitaCore:GetChatManager():QueueCommand(1, string.format('/la set Cure_Weapons %d', ui.late_cure_hold or 1));
        end
    end
end

-- The job's set ids: data.jobs' list (removed ones are dropped in build_sets). Sets from other jobs can't be
-- added any more (s.set_added from 1.1.4 is ignored): their rules may not fit the job.
function actions.job_set_ids(abbr)
    local ids = {};
    for _, id in ipairs(data.jobs[abbr] or {}) do table.insert(ids, id); end
    for _, id in ipairs(data.extra_sets or {}) do                     -- (the subjob sets this job doesn't have of its own)
        if data.sets[id] and not in_list(ids, id) then table.insert(ids, id); end
    end
    return ids;
end

function actions.set_removed(abbr, id)
    for _, r in ipairs(s.set_removed[abbr] or {}) do if r == id then return true; end end
    return false;
end

-- Weapon sets this export has (data.weapon_locks with weapons picked): { {set, command, name} ... }
function actions.wlocks(have)
    local out = {};
    for _, w in ipairs(data.weapon_locks or {}) do if have[w[1]] then table.insert(out, w); end end
    return out;
end
-- The weapon sets as Lua literals for GearSwap / LuAshitacast: command -> set, set -> name, and the /weapons order
function actions.wlock_literals(have)
    local c, l, o = {}, {}, {};
    for _, w in ipairs(actions.wlocks(have)) do
        table.insert(c, string.format('%s = %q', w[2], w[1]));
        table.insert(l, string.format('%s = %q', w[1], w[3]));
        table.insert(o, string.format('%q', w[1]));
    end
    return '{ ' .. table.concat(c, ', ') .. ' }', '{ ' .. table.concat(l, ', ') .. ' }', '{ ' .. table.concat(o, ', ') .. ' }';
end

-- Slash commands a gear-swap export answers (/pdt, /mdt, /hybrid, /idle...), as a Lua table literal
function actions.slash_cmds(have)
    local c = { 'idle' };
    if have.PDT then table.insert(c, 'pdt'); end
    if have.MDT then table.insert(c, 'mdt'); end
    if have.TP_Hybrid and not have.__nohybrid then table.insert(c, 'hybrid'); end   -- PLD: TP_Hybrid is its engaged set anyway
    if have.TP_Acc then table.insert(c, 'acc'); end
    if have.TP_Pet then table.insert(c, 'petonly'); end
    if have.Evasion then table.insert(c, 'eva'); end
    if have.Nuke_MB then table.insert(c, 'mb'); end
    if have.TH then table.insert(c, 'th'); end
    if have.Refresh then table.insert(c, 'refresh'); end
    if have.Regain then table.insert(c, 'regain'); table.insert(c, 'reg'); end   -- (/reg = the short /regain)
    if have.Learn then table.insert(c, 'learn'); end                  -- (BLU: the AF hands while learning)
    if have.DW then table.insert(c, have.__lockcmd or 'dw'); end
    local wl = actions.wlocks(have);
    for _, w in ipairs(wl) do table.insert(c, w[2]); end
    if #wl > 0 then table.insert(c, 'weapons'); end
    if have.Leveling then table.insert(c, 'leveling'); end
    if have.PetRanged and have.PetTank then table.insert(c, 'petranged'); end
    if have.__jugs then table.insert(c, 'jug'); table.insert(c, 'loyaljug'); end
    for _, x in ipairs({ 'echad', 'empress', 'emperor', 'anniversary', 'decennial', 'sprout' }) do table.insert(c, x); end
    local parts = {};
    for _, x in ipairs(c) do table.insert(parts, x .. ' = true'); end
    -- (have.__jugs is a flag, not a set: keep it out of the set checks below this point)
    return '{ ' .. table.concat(parts, ', ') .. ' }', c;
end

function actions.list_without(t, v)
    local out = {};
    for _, x in ipairs(t or {}) do if x ~= v then table.insert(out, x); end end
    return out;
end

-- Take a set out of a job (it leaves the list and every export), or put one back / add a new one
function actions.remove_set(abbr, id)
    s.set_added[abbr] = actions.list_without(s.set_added[abbr], id);
    if in_list(data.jobs[abbr] or {}, id) or id == 'SP' or id == 'WS' or id:find('^ws:') then
        if not actions.set_removed(abbr, id) then
            s.set_removed[abbr] = s.set_removed[abbr] or {};
            table.insert(s.set_removed[abbr], id);
        end
    end
    settings.save();
end

function actions.add_set(abbr, id)
    s.set_removed[abbr] = actions.list_without(s.set_removed[abbr], id);
    if not in_list(data.jobs[abbr] or {}, id) and id ~= 'SP' and id ~= 'WS' and not id:find('^ws:') then
        s.set_added[abbr] = actions.list_without(s.set_added[abbr], id);
        table.insert(s.set_added[abbr], id);
    end
    settings.save();
end

local function build_sets(job_id)
    local abbr, list = JOBS[job_id], {};
    local wjob = in_list(data.weapon_jobs, abbr);
    local jr = (data.job_range or {})[abbr] or {};
    if #jr > 0 then                                                  -- (SAM's bow rules only once you own a bow / gun for the job:
        local has = false;                                           --  without one the ammo slot is free like any job's)
        for _, it in ipairs(owned) do
            -- (a real bow / gun: it goes in the range slot - arrows and bullets have the skill too - and you can wear it now)
            if (it.skill == 25 or it.skill == 26) and bit.band(it.slots or 0, 0x0004) ~= 0
                    and bit.band(it.jobs or 0, bit.lshift(1, job_id)) ~= 0 and (tonumber(it.level) or 0) <= job_level(job_id) then
                has = true;
                break;
            end
        end
        if not has then jr = {}; end
    end
    local function range_for(kind, id, current)
        if current then return current; end
        if in_list(jr, kind) or in_list(jr, id) then return 'any'; end
        return nil;
    end
    -- BiS ranged weapon for this job (Tonzoffun / Annihilator / Death Penalty). The set may wear the range slot
    -- (and ammo), but only with YOUR weapon from the list - never a different one, so a shot is never cancelled.
    local rw = (data.ranged_weapons or {})[abbr];
    local function attach_ranged(entry, skill_name)
        local weapon = rw and skill_name and rw[skill_name];
        if weapon then
            entry.range, entry.range_weapon, entry.range_skill = 'both', weapon, SKILL_IDS[skill_name];
            entry.pref_slots = entry.pref_slots or {};
            entry.pref_slots.range, entry.pref_slots.ammo = true, true;
        end
    end
    local function job_ranged_skill()
        if rw and rw.Archery then return 'Archery'; end
        if rw and rw.Marksmanship then return 'Marksmanship'; end
        return nil;
    end
    for _, id in ipairs(actions.job_set_ids(abbr)) do
        if id == 'SP' then
            local sp = (data.sp_abilities or {})[abbr];
            local fam = sp and (data.summit or {})[sp[2]];
            if sp and fam then
                local fixed = {};
                for k, v in pairs(fam) do fixed[k] = v; end
                for k, v in pairs(sp[3] or {}) do fixed[k] = v; end   -- pieces for the ability itself (DRG: Fjoturangon)
                table.insert(list, { id = 'SP', name = 'SP_' .. xml_set_name(sp[1]), label = sp[1] .. ' (2-hour, ' .. sp[2] .. ' set)',
                                     kind = 'other', base_weights = {}, caps = {}, weapons = false,
                                     fixed = fixed, sp_ability = sp[1] });
            end
        elseif id == 'WS' then
            local generic = nil;
            for _, ws in ipairs(data.weaponskills) do
                if in_list(ws.jobs, '*') and ws.kind == ((abbr == 'RNG') and 'ranged' or 'physical') and generic == nil then
                    generic = ws;
                end
            end
            generic = generic or data.weaponskills[1];
            table.insert(list, { id = 'WS', name = 'WS', label = 'WS - Default (any weaponskill)', kind = 'ws', ws = generic,
                                 range = range_for('ws', 'WS') });
            local weapons = (data.job_weapons or {})[abbr];
            for _, ws in ipairs(data.weaponskills) do
                local weapon_ok = weapons == nil or (ws.skill and in_list(weapons, SKILL_NAMES[ws.skill]));
                local moved = ((data.ws_to_set or {})[abbr] or {})[ws.name];   -- worn in another set (PLD Atonement)
                if not in_list(ws.jobs, '*') and in_list(ws.jobs, abbr) and weapon_ok and not moved then
                    local entry = { id = 'ws:' .. ws.name, name = xml_set_name(ws.name), label = 'WS - ' .. ws.name,
                                    kind = 'ws', ws = ws, range = range_for('ws', 'ws:' .. ws.name) };
                    if ws.skill == 25 or ws.skill == 26 or ws.skill == 27 then attach_ranged(entry, SKILL_NAMES[ws.skill]); end
                    table.insert(list, entry);
                end
            end
        else
            local def = data.sets[id];
            if def then
                local in_wset = in_list((data.weapon_sets or {})[abbr], id);
                local entry = {
                    id = id, name = def.name or id, label = ((data.job_labels or {})[abbr] or {})[id] or def.label or id, kind = def.kind or 'other',
                    base_weights = (def.weights_by_job and def.weights_by_job[abbr]) or def.weights, caps = def.caps or {},
                    weapons = (def.weapons and wjob) or def.always_weapons or in_wset or false, range = range_for(def.kind or 'other', id, def.range),
                    fixed = def.fixed or (def.fixed_by_job and def.fixed_by_job[abbr]), fallback = def.fallback, buff = def.buff, engaged_buff = def.engaged_buff, buff_any = def.buff_any, ws_only = def.ws_only,
                    info = def.info, obi = def.obi, instrument = def.instrument,
                    keeps_ammo = def.keeps_ammo, mp_sub = def.mp_sub, avatars = def.avatars, wlock = def.wlock,
                };
                local pref = {};
                if in_wset then pref.main, pref.sub = true, true; end          -- melee weapons only from your list
                for _, k in ipairs(def.pref_slots or {}) do pref[k] = true; end
                if next(pref) then entry.pref_slots = pref; end
                if def.ranged then attach_ranged(entry, def.ranged == 'job' and job_ranged_skill() or def.ranged); end
                if def.ranged == 'job' and abbr == 'RNG' then entry.label = entry.label .. ' (bow)'; end
                -- Shooting sets without a listed ranged weapon (THF): the ammo slot holds what you shoot, never swap it
                if def.ranged and entry.range ~= 'both' then entry.no_ammo = true; end
                if def.pet_food then
                    local food = actions.best_pet_food(job_id);
                    local fixed = {};
                    for k, v in pairs(entry.fixed or {}) do fixed[k] = v; end
                    fixed.ammo = food;
                    entry.fixed = fixed;
                    if food == nil then entry.no_ammo = true; end
                end
                table.insert(list, entry);
                if id == 'Idle' and actions.tod_owned() then            -- (gear that changes with the time of day: by day here, a night twin
                    entry.tod = 'day';                                -- after it - your file wears it at night)
                    local night = {};
                    for k, v in pairs(entry) do night[k] = v; end
                    night.id, night.name, night.tod = 'Idle_Night', 'Idle_Night', 'night';
                    night.label = entry.label .. ' - at night';
                    table.insert(list, night);
                end
            end
        end
    end
    -- Jobs that keep a weapon in the range slot (SAM's bow): a set that doesn't handle the range slot must not
    -- swap ammo either. Non-matching ammo (a Tathlum) makes the game take the bow off.
    if #jr > 0 then
        for _, entry in ipairs(list) do
            if entry.range == nil then entry.no_ammo, entry.ammo_pick = true, true; end   -- (you can still pick one yourself)
        end
    end
    -- Jobs that keep one item in the range slot in EVERY set (BRD: the instrument). Swapping it resets TP, so
    -- every set wears the same piece and never touches ammo (ammo would take the instrument off).
    local kr = (data.keep_range or {})[abbr];
    local kr_songs = (data.keep_range_songs or {})[abbr];
    if kr then
        local keep = nil;
        for _, n in ipairs(kr) do                                -- the listed ones first (Gjallarhorn)
            for _, it in ipairs(owned) do
                if keep == nil and name_key(it.name) == name_key(n) then keep = it.name; end
            end
        end
        if keep == nil then                                       -- otherwise your best instrument for songs
            local w = ((data.sets or {}).Songs_Buff or {}).weights or {};
            local best, best_score = nil, -1;
            local lvl = job_level(job_id);
            for _, it in ipairs(owned) do
                local only = ui.job_restrict[it.name:lower()];
                local job_ok = only and in_list(only, abbr) or (not only and bit.band(it.jobs, bit.lshift(1, job_id)) ~= 0);
                if INSTRUMENTS[it.skill] and job_ok and (s.ignore_level or it.level <= lvl) then
                    local sc = it.level * 0.001;                  -- ties: the higher level one
                    for k, v in pairs(it.stats or {}) do sc = sc + v * (w[k] or 0); end
                    if sc > best_score then best, best_score = it.name, sc; end
                end
            end
            keep = best;
        end
        for _, entry in ipairs(list) do
          entry.no_ammo = true;
          -- BRD: sets that aren't songs leave the range slot alone (the instrument you have on stays on)
          if not (kr_songs and entry.range ~= 'instrument') then
            entry.bis_range = entry.instrument or kr[1];
            -- A set with its own instrument (BRD Ballad, Lullaby / Finale: Terpander) wears it when you own it
            local mine = nil;
            if entry.instrument then
                for _, it in ipairs(owned) do
                    if mine == nil and name_key(it.name) == name_key(entry.instrument) then mine = it.name; end
                end
            end
            if mine or keep then
                entry.range, entry.range_weapon = 'keep', mine or keep;
                entry.pref_slots = entry.pref_slots or {};
                entry.pref_slots.range = true;                    -- only that piece, never another instrument
            else
                entry.range = nil;                                -- no instrument owned: leave the slot alone
            end
          end
        end
    end
    -- Jobs that keep one ammo in every set except weaponskills (NIN: Yoru Shuriken). Weaponskills pick their own.
    local ka = (data.keep_ammo or {})[abbr];
    if ka then
        local keep = nil;
        for _, n in ipairs(ka) do
            for _, it in ipairs(owned) do
                if keep == nil and name_key(it.name) == name_key(n) then keep = it.name; end
            end
        end
        if keep == nil then                                          -- no Yoru Shuriken: your best shuriken instead (the
            local lvl, best = job_level(job_id), nil;                --  highest level throwing ammo you can wear now), so a
            for _, it in ipairs(owned) do                            --  weaponskill's Bomb Core never stays on afterwards
                if it.skill == 27 and bit.band(it.slots or 0, 0x0008) ~= 0 and bit.band(it.jobs or 0, bit.lshift(1, job_id)) ~= 0
                        and (s.ignore_level or (tonumber(it.level) or 0) <= lvl)
                        and (best == nil or (tonumber(it.level) or 0) > (tonumber(best.level) or 0)) then
                    best = it;
                end
            end
            keep = best and best.name or nil;
        end
        for _, entry in ipairs(list) do
            if entry.kind ~= 'ws' then
                entry.bis_ammo = ka[1];
                if keep then
                    entry.ammo_item = keep;
                    entry.pref_slots = entry.pref_slots or {};
                    entry.pref_slots.ammo = true;                 -- only that piece, nothing else in ammo
                else
                    entry.no_ammo = true;                         -- not owned: leave the ammo slot alone
                end
            end
        end
    end
    -- "/NIN /DNC Weapons": the two weapons worn whenever you sub NIN or DNC (picked by hand, never automatic)
    if not (data.no_dwpair or {})[abbr] then
        table.insert(list, { id = 'DWPAIR', name = 'DWPAIR', label = '/NIN /DNC Weapons', kind = 'dwpair', dwpair = true,
                             base_weights = {}, caps = {}, weapons = true, fixed = {} });
    end
    -- (The Leveling set is gone: at level 30 and below every set counts the Lv1-30 bonuses itself - actions.fold30)
    -- Sets you switched off (the switch in the sidebar) stay listed, greyed out, and are left out of every export
    for _, e in ipairs(list) do
        -- a subjob set (not the job's own): its own section, MP counts (the subjob's), off until you switch it on
        if in_list(data.extra_sets or {}, e.id) and not in_list(data.jobs[abbr] or {}, e.id) then
            e.extra, e.mp_sub = true, true;
        end
        if actions.set_removed(abbr, e.id) or (e.extra and not in_list(s.set_added[abbr] or {}, e.id)) then e.disabled = true; end
    end
    -- Lockstyle: the look you want, picked by hand (or imported from what you wear). Nothing is chosen
    -- automatically and it never swaps gear; the addon locks it on when you log in or change job.
    table.insert(list, { id = 'Lockstyle', name = 'Lockstyle', label = 'Lockstyle (your look)', kind = 'lockstyle',
                         base_weights = {}, caps = {}, weapons = true, range = 'any', fixed = {}, lockstyle = true });
    -- Crafting: your crafting gear for the craft you pick (/crafter puts it on). The same set for every job; never exported.
    table.insert(list, { id = 'Crafting', name = 'Crafting', label = 'Crafting gear (/crafter)', kind = 'crafting',
                         base_weights = {}, caps = {}, weapons = true, crafting = true });
    -- Fishing: its own set and picks (/fishing), so it never changes your crafting gear
    table.insert(list, { id = 'Fishing', name = 'Fishing', label = 'Fishing gear (/fishing)', kind = 'crafting',
                         base_weights = {}, caps = {}, weapons = true, crafting = true, craft = 'fishing' });
    for _, e in ipairs(list) do e.abbr = abbr; end
    return list;
end

-- The sets an export writes: every set of the job that is switched on
function actions.export_sets(job_id)
    local out = {};
    for _, desc in ipairs(build_sets(job_id)) do
        if not desc.disabled and not desc.crafting then table.insert(out, desc); end
    end
    return out;
end

local function weights_for(job_id, desc)
    local w = {};
    if desc.kind == 'ws' then
        w = ws_weights(desc.ws);
    else
        for k, v in pairs(desc.base_weights or {}) do w[k] = v; end
        if desc.kind == 'tp' and dw_active(job_id) then w.dw = data.dual_wield_weight or 5; end
    end
    -- "Polearm skill +7" etc. count like Combat Skill, but only for the weapon types this job uses
    if w.combatskill and w.combatskill > 0 and S and S.SKILL_KEY then
        for _, sn in ipairs((data.job_weapons or {})[JOBS[job_id]] or {}) do
            local k = S.SKILL_KEY[sn];
            if k and w[k] == nil then w[k] = w.combatskill; end
        end
    end
    -- Jobs with no MP of their own: MP / Refresh are worth nothing (no Royal Cloak, Wivre Hairpin on MNK).
    -- Magic accuracy, MAB and Fast Cast stay: NIN Ninjutsu / Utsusemi and COR Quick Draw use them.
    if in_list(data.no_mp_jobs, JOBS[job_id]) and not desc.mp_sub then
        for _, k in ipairs({ 'mp', 'refresh', 'hmp', 'cmp' }) do w[k] = nil; end
    end
    return w;
end

----------------------------------------------------------------------------------------------------
-- Optimization
----------------------------------------------------------------------------------------------------
local function is_excluded(name)
    local n = (name or ''):lower();
    return ui.data_excl[n];
end

-- data.set_exclude: an item never used in one job's set (e.g. no Shukuyu Ring in NIN TP)
local function set_excluded(job_id, desc, name)
    local by_set = (data.set_exclude or {})[JOBS[job_id]] or {};
    for _, list in ipairs({ by_set[desc.id] or {}, by_set['*'] or {} }) do   -- '*' = every set of the job
        for _, n in ipairs(list) do
            if name_key(n) == name_key(name) then return true; end
        end
    end
    return false;
end

local function score_of(stats, w)
    local total = 0;
    for k, v in pairs(stats) do
        local wk = w[k];
        if wk then total = total + v * wk; end
    end
    return total;
end

-- Armor set bonuses (data.set_bonuses): pieces of one Salvage / Assault family in head / body / hands / legs / feet
actions.ARMOR_SLOTS = { head = true, body = true, hands = true, legs = true, feet = true };
function actions.add_set_bonuses(assign, w, totals)
    local list = data and data.set_bonuses;
    if list == nil then return; end
    for _, sb in ipairs(list) do
        if w[sb.stat] then
            local n = 0;
            for slot, c in pairs(assign) do
                if actions.ARMOR_SLOTS[slot] and c.item and c.item.name then
                    local k = c.item._sbkey;
                    if k == nil then k = c.item.name:lower():gsub('[^%w]', ''); c.item._sbkey = k; end
                    for _, pre in ipairs(sb.prefixes) do
                        if k:sub(1, #pre) == pre then n = n + 1; break; end
                    end
                end
            end
            local v = n > 0 and (sb.values[math.min(n, #sb.values)] or 0) or 0;
            if v ~= 0 then totals[sb.stat] = (totals[sb.stat] or 0) + v; end
        end
    end
end

local function set_totals(assign, w)
    local totals = {};
    for _, c in pairs(assign) do
        for k, v in pairs(c.item.stats) do
            if w[k] then totals[k] = (totals[k] or 0) + v; end
        end
    end
    actions.add_set_bonuses(assign, w, totals);
    return totals;
end

local function capped(k, v, caps)
    local cap = caps[k];
    if cap == nil then return v; end
    if cap >= 0 then return math.min(v, cap); end
    return math.max(v, cap);
end

local function set_score(assign, w, caps)
    local sc = 0;
    for k, v in pairs(set_totals(assign, w)) do sc = sc + capped(k, v, caps) * w[k]; end
    return sc;
end

local function can_wear(item, job_id, lvl, strict)
    local only = ui.job_restrict[item.name:lower()];
    if only then
        if not in_list(only, JOBS[job_id]) then return false; end
    elseif bit.band(item.jobs, bit.lshift(1, job_id)) == 0 then
        return false;
    end
    if (strict or not s.ignore_level) and item.level > lvl then return false; end
    return true;
end

local function sub_ok(main, sub, dw)
    if sub == nil then return true; end
    local mi = main and main.item;
    if mi and mi.skill == SKILL_H2H then return false; end
    if mi and TWO_HANDED[mi.skill] then return sub.item.skill == 0 and sub.item.shield == 0; end   -- grip
    if sub.item.shield > 0 then return true; end                                                    -- shield
    if sub.item.skill > 0 and not TWO_HANDED[sub.item.skill] then return dw; end                   -- off-hand weapon
    return false;                                                                                   -- grip without 2H
end

-- bis_only = true: a fixed set (Chakra, Focus, 2-hour...) only uses its listed slots, as in the Best in Slot view.
-- Otherwise it shows every slot: the listed pieces plus empty slots you can fill with the dropdown.
local function active_slots(desc, bis_only)
    local list = {};
    if desc.info or desc.dwpair then return list; end      -- an info panel / the weapon pair: no gear cards
    if desc.crafting then                                  -- (crafting gear: no Best in Slot, no range / ammo but for Fishing: rod + bait)
        if bis_only then return list; end
        for _, def in ipairs(SLOTS) do
            if desc.craft == 'fishing' or (not def.ranged and def.key ~= 'ammo') then table.insert(list, def); end
        end
        return list;
    end
    if desc.lockstyle then                                 -- only the slots you can see: weapons + armor, no BiS
        if bis_only then return list; end
        for _, def in ipairs(SLOTS) do
            if look.slots[def.key] then table.insert(list, def); end
        end
        return list;
    end
    if desc.fixed and bis_only then
        for _, def in ipairs(SLOTS) do
            if desc.fixed[def.key] then table.insert(list, def); end
        end
        return list;
    end
    for _, def in ipairs(SLOTS) do
        local use = true;
        if def.weapon then use = desc.weapons and s.weapons; end
        if def.ranged then use = (desc.range == 'instrument' or desc.range == 'any' or desc.range == 'both' or desc.range == 'keep'); end
        -- Best in Slot view: the job's kept range piece (GEO Dunna, BRD Gjallarhorn) shows even when you don't own it yet
        if def.ranged and bis_only and desc.bis_range then use = true; end
        if def.key == 'ammo' and desc.range ~= nil and desc.range ~= 'both' then use = false; end
        if def.key == 'ammo' and desc.no_ammo then use = (desc.ammo_pick and not bis_only) and true or false; end
        if def.key == 'ammo' and bis_only and desc.bis_ammo then use = true; end         -- NIN: Yoru Shuriken, owned or not
        -- ...and any slot the job's BiS reference set lists (COR / WAR weapons), so everyone sees the full BiS
        if not use and bis_only and desc.abbr and ((BIS_REF[desc.abbr] or {})[desc.id] or {})[def.key] then use = true; end
        -- A weapon you picked yourself (arrow on the Main / Sub / Range card) is used in any job, melee jobs too
        if not use and not bis_only and (def.weapon or def.ranged) and desc.abbr then
            local pick = (ui.pins[desc.abbr .. '|' .. desc.id] or {})[def.key];
            if type(pick) == 'table' and pick.name then use = true; end
        end
        if use then table.insert(list, def); end
    end
    return list;
end

local function slot_candidate_ok(def, item, desc)
    local sets = ui.set_restrict[item.name:lower()];
    if sets and not in_list(sets, desc.id) then return false; end
    if def.key == 'ammo' and item.skill > 0 and not (desc.range == 'both' and desc.range_skill == item.skill) then return false; end  -- ammunition follows the weapon
    if def.key == 'range' and desc.range == 'both' and desc.range_skill and item.skill ~= desc.range_skill then return false; end
    if def.key == 'main' and item.skill == 0 then return false; end
    if def.key == 'range' and desc.range == 'instrument' and not INSTRUMENTS[item.skill] then return false; end
    if def.key == 'range' and desc.range == 'any' and item.skill == 0 then return false; end
    return true;
end


local function same_piece(c, pin, loose)
    if type(pin.name) == 'table' then
        for _, n in ipairs(pin.name) do
            if name_key(c.item.name) == name_key(n) then return true; end
        end
        return false;
    end
    if loose then return name_key(c.item.name) == name_key(pin.name); end
    return c.item.name == pin.name and c.item.where == pin.where;
end

local curated_for;   -- defined with the BiS code further down

-- Preferred items (data.lua) that apply to this job + set
local function preferred_for(job_id, desc)
    local names = {};
    for _, rule in ipairs(data.preferred or {}) do
        local ok = true;
        if rule.jobs and not in_list(rule.jobs, JOBS[job_id]) then ok = false; end
        if ok and rule.sets and not in_list(rule.sets, desc.id) then ok = false; end
        if ok and rule.ws then
            if desc.kind ~= 'ws' or desc.ws == nil then
                ok = false;
            elseif rule.ws == 'single' then
                ok = (desc.ws.hits or 1) == 1;
            elseif rule.ws == 'multi' then
                ok = (desc.ws.hits or 1) > 1;
            end
        end
        if ok and rule.ws_stat then
            ok = desc.kind == 'ws' and desc.ws ~= nil and ((desc.ws.mods or {})[rule.ws_stat] or 0) > 0;
        end
        -- ws_names = only these weaponskills (e.g. Fotia on the fTP-replicating ones)
        if ok and rule.ws_names then
            ok = desc.kind == 'ws' and desc.ws ~= nil and in_list(rule.ws_names, desc.ws.name);
        end
        if ok and not rule.sets and not rule.ws and not rule.ws_stat and not rule.ws_names then ok = false; end
        if ok then for _, n in ipairs(rule.items or {}) do table.insert(names, n); end end
    end
    return names;
end

-- pins: slot -> {name, where} (force a piece), false (force empty), nil (optimizer decides)
function actions.opt0(job_id, desc, pins, pool)
    local w, caps = weights_for(job_id, desc), desc.caps or {};
    local pure = pool ~= nil;                -- BiS mode: whole game, base stats, no picks/preferred/fixed
    local lvl, dw = pure and (data.bis_level or 75) or job_level(job_id), dw_active(job_id);
    if not pure and lvl <= 30 then w = actions.fold30(w); end        -- (level 30 and below: Lv1-30 bonuses count)
    local slots = active_slots(desc, pure);
    pool = pool or owned;
    pins = pure and {} or (pins or {});
    if not pure and not desc.ammo_item and not desc.keeps_ammo and not actions.ammo_swap(JOBS[job_id]) then
        local p2 = {};                                   -- (a copy: the saved picks stay as they are)
        for k, v in pairs(pins) do p2[k] = v; end
        p2.ammo = false;                                 -- "Swap ammo" off: this job's sets leave the ammo slot alone
        pins = p2;
    end
    if not pure and desc.ammo_pick and pins.ammo == nil then
        local p2 = {};                                   -- (SAM with a bow: no ammo unless you picked one - a Tathlum takes the bow off)
        for k, v in pairs(pins) do p2[k] = v; end
        p2.ammo = false;
        pins = p2;
    end
    if not pure and (desc.id == 'CallBeast' or desc.id == 'BestialLoyalty') and s.jug_pick == false then
        local p2 = {};                                   -- ("Pick my jug" off: Call Beast leaves the jug your macro put on)
        for k, v in pairs(pins) do p2[k] = v; end
        p2.ammo = false;
        pins = p2;
    end
    if not pure and desc.crafting then pool = actions.craft_pool(); end
    if not pure and not desc.lockstyle and not desc.crafting and not desc.dwpair and desc.id ~= 'DW' and not desc.wlock and not actions.weapon_swap(JOBS[job_id]) then
        local p2 = {};                                   -- (a copy: the saved picks stay as they are)
        for k, v in pairs(pins) do p2[k] = v; end
        p2.main, p2.sub = false, false;                  -- "Swap weapons" off: this job's sets leave Main / Sub alone
        if desc.range == 'keep' and (data.keep_range_songs or {})[JOBS[job_id]] and p2.range == nil then
            p2.range = false;                            -- ...and BRD's instrument (a skill-up harp stays on)
        end
        pins = p2;
    end
    if desc.fixed and not pure then
        local merged = {};
        -- The listed pieces; every other slot stays empty (so the set only swaps what it needs)
        -- unless you pick something for it with the dropdown
        for _, def in ipairs(slots) do merged[def.key] = false; end
        for k, v in pairs(desc.fixed) do merged[k] = { name = v, alt = desc.fallback and desc.fallback[k] }; end
        for k, v in pairs(pins) do merged[k] = v; end
        pins = merged;
    end

    local full, cands = {}, {};
    -- The sets you stand in (Idle, PDT, MDT, Evasion, Resting, Refresh): between two close pieces the higher-level one
    -- wins (+0.004 a level, so a level 20 piece needs a real edge to beat a level 75 one); only pieces that score at all
    local lv_tie = desc.kind ~= 'tp' and desc.kind ~= 'ws' and actions.base_set(desc);
    for _, def in ipairs(slots) do
        local all, list = {}, {};
        for idx, item in ipairs(pool) do
            -- Lockstyle: any piece you own that fits the slot, whatever its job or level
            if bit.band(item.slots, def.mask) ~= 0 and (desc.lockstyle or can_wear(item, job_id, lvl, pure or actions.lvl_cap ~= nil)) then
                local c = { idx = idx, item = item, score = score_of(item.stats, w) };
                if desc.crafting then c.score = (item.skill ~= 48) and actions.craft_score(desc.craft or actions.craft_now(), item.name, item.desc or '') or 0; end   -- (rods / bait: you pick them)
                if lv_tie and c.score > 0 then c.score = c.score + (tonumber(item.level) or 0) * 0.004; end
                table.insert(all, c);
                if c.score > 0 and not is_excluded(item.name) and not set_excluded(job_id, desc, item.name)
                        and slot_candidate_ok(def, item, desc) then
                    table.insert(list, c);
                end
            end
        end
        table.sort(all, function(x, y) return x.score > y.score; end);
        table.sort(list, function(x, y) return x.score > y.score; end);
        if pure then
            -- BiS: an item's +1 version replaces it (Defending Ring +1, not Defending Ring)
            local plus = {};
            for _, c in ipairs(list) do plus[name_key(c.item.name)] = true; end
            local kept = {};
            for _, c in ipairs(list) do
                if not plus[name_key(c.item.name .. ' +1')] then table.insert(kept, c); end
            end
            list = kept;
            while #list > 25 do table.remove(list); end
            all = list;
        end
        if desc.pref_slots and desc.pref_slots[def.key] then list = {}; end   -- these slots only take your listed pieces
        full[def.key], cands[def.key] = all, list;
    end

    local assign, used, locked = {}, {}, {};
    for _, def in ipairs(slots) do
        local pin = pins[def.key];
        if pin == false then
            locked[def.key] = true;
        elseif pin then
            for pass = 1, 2 do
                for _, c in ipairs(full[def.key]) do
                    if not used[c.idx] and same_piece(c, pin, pass == 2) then
                        assign[def.key], used[c.idx], locked[def.key] = c, true, true;
                        break;
                    end
                end
                if locked[def.key] then break; end
            end
            if not locked[def.key] and pin.alt then
                for _, c in ipairs(full[def.key]) do
                    if not used[c.idx] and same_piece(c, { name = pin.alt }, true) then
                        assign[def.key], used[c.idx], locked[def.key] = c, true, true;
                        break;
                    end
                end
            end
        end
    end

    -- Preferred gear from data.lua (user picks always win)
    local forced, wanted = {}, {};
    local prefer_names, n_rules = {}, 0;
    if not pure then
        prefer_names = preferred_for(job_id, desc);
        if desc.range_weapon then table.insert(prefer_names, desc.range_weapon); end
        if desc.ammo_item then table.insert(prefer_names, desc.ammo_item); end
        n_rules = #prefer_names;                 -- your explicit rules (data.lua) come first and always win
        local ref = curated_for and curated_for(job_id, desc);
        if ref then
            for _, n in pairs(ref) do
                if type(n) == 'table' then for _, x in ipairs(n) do table.insert(prefer_names, x); end
                else table.insert(prefer_names, n); end
            end
        end
    end
    -- One entry per listed name, each claiming its own copy: a name listed twice (two Ghillie Earrings) uses two copies
    local claimed = {};
    for order, pname in ipairs(prefer_names) do
        local lname = name_key(pname);
        local found = nil;
        for _, def in ipairs(slots) do
            if not found then
                for _, c in ipairs(full[def.key]) do
                    if not claimed[c.idx] and name_key(c.item.name) == lname then found = c; break; end
                end
            end
        end
        if found then
            claimed[found.idx] = true;
            table.insert(wanted, { c = found, order = order, pri = (order <= n_rules) and 1 or 2 });
        end
    end
    table.sort(wanted, function(a, b)
        if a.pri ~= b.pri then return a.pri < b.pri; end         -- explicit rules beat the BiS reference
        if math.abs(a.c.score - b.c.score) > 1e-6 then return a.c.score > b.c.score; end
        return a.order < b.order;
    end);
    for _, wnt in ipairs(wanted) do
        if not used[wnt.c.idx] then
            for _, def in ipairs(slots) do
                if not locked[def.key] and bit.band(wnt.c.item.slots, def.mask) ~= 0 then
                    -- the same item can be listed under several slots (ears/rings); take this slot's entry
                    local entry = nil;
                    for _, c2 in ipairs(full[def.key]) do if c2.idx == wnt.c.idx then entry = c2; break; end end
                    if entry then
                        assign[def.key], used[entry.idx], locked[def.key], forced[def.key] = entry, true, true, true;
                        break;
                    end
                end
            end
        end
    end

    for _, def in ipairs(slots) do
        if not locked[def.key] then
            for _, c in ipairs(cands[def.key]) do
                if not used[c.idx] and (def.key ~= 'sub' or sub_ok(assign.main, c, dw)) then
                    assign[def.key], used[c.idx] = c, true;
                    break;
                end
            end
        end
    end

    -- Normal + HQ versions that don't work together (data.lua no_stack, e.g. Brutal Earring + Brutal Earring +1):
    -- keep the better one (a slot you picked by hand wins), the other slot takes its next best piece
    local fam = actions.stack_family;
    do
        local keep = {};
        for _, def in ipairs(slots) do
            local c = assign[def.key];
            local f = c and fam(c.item.name);
            if f then
                local k = keep[f];
                if k == nil or (locked[def.key] and not locked[k]) or (not locked[k] and c.score > assign[k].score) then keep[f] = def.key; end
            end
        end
        for _, def in ipairs(slots) do
            local c = assign[def.key];
            local f = c and fam(c.item.name);
            if f and keep[f] ~= def.key and not locked[def.key] then
                used[c.idx] = nil; assign[def.key] = nil;
                for _, alt in ipairs(cands[def.key]) do
                    local af = fam(alt.item.name);
                    if not used[alt.idx] and (af == nil or keep[af] == nil) then
                        assign[def.key], used[alt.idx] = alt, true;
                        if af then keep[af] = def.key; end
                        break;
                    end
                end
            end
        end
    end

    -- BiS mode: your own copy and the game-data copy of an item are the same piece
    if pure then
        local seen = {};
        for _, def in ipairs(slots) do
            local c = assign[def.key];
            if c then
                local k = name_key(c.item.name);
                if seen[k] and not locked[def.key] then
                    used[c.idx] = nil; assign[def.key] = nil;
                    for _, alt in ipairs(cands[def.key]) do
                        local ak = name_key(alt.item.name);
                        if not used[alt.idx] and not seen[ak] then assign[def.key], used[alt.idx] = alt, true; seen[ak] = true; break; end
                    end
                else
                    seen[k] = true;
                end
            end
        end
    end

    local best = set_score(assign, w, caps);
    for _ = 1, 10 do
        local improved = false;
        for _, def in ipairs(slots) do
            if not locked[def.key] then
                local cur, options = assign[def.key], cands[def.key];
                for i = 0, #options do
                    local c = options[i];
                    local valid = c ~= cur and (c == nil or not used[c.idx]);
                    if valid and pure and c then
                        local ck = name_key(c.item.name);
                        for k2, other in pairs(assign) do
                            if k2 ~= def.key and other and name_key(other.item.name) == ck then valid = false; end
                        end
                    end
                    if valid and c and fam(c.item.name) then         -- never swap in the other half of a no_stack pair
                        local cf = fam(c.item.name);
                        for k2, other in pairs(assign) do
                            if k2 ~= def.key and other and fam(other.item.name) == cf then valid = false; end
                        end
                    end
                    if valid and def.key == 'sub' and c then valid = sub_ok(assign.main, c, dw); end
                    if valid then
                        assign[def.key] = c;
                        local dropped = nil;
                        if def.key == 'main' and assign.sub and not locked.sub and not sub_ok(c, assign.sub, dw) then
                            dropped, assign.sub = assign.sub, nil;
                        end
                        local sc = set_score(assign, w, caps);
                        if sc > best + 1e-6 then
                            best = sc;
                            if cur then used[cur.idx] = nil; end
                            if c then used[c.idx] = true; end
                            if dropped then used[dropped.idx] = nil; end
                            cur, improved = c, true;
                        else
                            assign[def.key] = cur;
                            if dropped then assign.sub = dropped; end
                        end
                    end
                end
            end
        end
        if not improved then break; end
    end
    -- The sets you stand / fight in never leave an armor slot bare: a slot nothing scores in gets the piece with the
    -- most DEF you can wear (a suit like Kupo Suit takes the legs off while running; the Idle legs must come back on).
    -- A slot you set to "Leave empty" stays empty.
    if not pure and not desc.fixed and actions.base_set(desc) then
        local covers, hidden = data.covers or {}, {};
        for _, c in pairs(assign) do
            for _, hs in ipairs(covers[c.item.name] or {}) do hidden[hs] = true; end   -- a slot a worn piece covers
        end
        for _, def in ipairs(slots) do
            local k = def.key;
            if assign[k] == nil and not hidden[k] and pins[k] ~= false and k ~= 'main' and k ~= 'sub' and k ~= 'range' and k ~= 'ammo' then
                local pick = nil;
                for _, c in ipairs(full[k]) do
                    local d0 = c.item.stats and c.item.stats.def or 0;
                    if not used[c.idx] and d0 > 0 and covers[c.item.name] == nil and not is_excluded(c.item.name) and not set_excluded(job_id, desc, c.item.name)
                            and slot_candidate_ok(def, c.item, desc) then
                        local pd = pick and (pick.item.stats.def or 0) or -1;
                        if pick == nil or d0 > pd or (d0 == pd and (c.item.level or 0) > (pick.item.level or 0)) then pick = c; end
                    end
                end
                if pick then assign[k], used[pick.idx] = pick, true; end
            end
        end
    end
    return assign, best, full, w, forced;
end
-- data.time_stats: gear whose stats depend on the time of day (Serpentes Cuffs: Regen by day, Refresh at night). A set
-- marked with a time (desc.tod = 'day' / 'night': the Idle set and its night twin) is worked out with that time's stats
-- added to those pieces, then they're put back exactly as they were.
function actions.tod_apply(phase)
    local T, undo = data and data.time_stats, {};
    if type(T) ~= 'table' then return undo; end
    for _, it in ipairs(owned) do
        local t = T[(it.name or ''):lower()];
        local add = t and t[phase];
        if add and it.stats then
            local old = {};
            for k, v in pairs(add) do old[k] = it.stats[k] or false; it.stats[k] = (it.stats[k] or 0) + v; end
            undo[#undo + 1] = { it, old };
        end
    end
    return undo;
end
function actions.tod_undo(undo)
    for _, u in ipairs(undo or {}) do
        for k, v in pairs(u[2]) do u[1].stats[k] = (v ~= false) and v or nil; end
    end
end
function actions.tod_owned()                                       -- (do you own a piece with time-of-day stats?)
    local T = data and data.time_stats;
    if type(T) ~= 'table' then return false; end
    for _, it in ipairs(owned) do if T[(it.name or ''):lower()] then return true; end end
    return false;
end
function actions.tod_same(desc, assign, built)                     -- (the night Idle the same as the day one: not exported)
    if not (desc and desc.tod == 'night') then return false; end
    for _, b in ipairs(built or {}) do
        if b.desc.id == 'Idle' then
            for k, c in pairs(assign) do
                local d = b.assign[k];
                if (c and c.item and c.item.name) ~= (d and d.item and d.item.name) then return false; end
            end
            for k, d in pairs(b.assign) do if assign[k] == nil and d then return false; end end
            return true;
        end
    end
    return false;
end
local function optimize(job_id, desc, pins, pool)
    if pool ~= nil or not (desc and desc.tod) then return actions.opt0(job_id, desc, pins, pool); end
    local undo = actions.tod_apply(desc.tod);
    local r = { pcall(actions.opt0, job_id, desc, pins, pool) };
    actions.tod_undo(undo);
    if not r[1] then error(r[2], 0); end
    return r[2], r[3], r[4], r[5], r[6];
end

-- Sets you stand or fight in (worn between actions): Idle..., Resting, PDT, MDT, Evasion, Refresh, TP sets
function actions.base_set(desc)
    local id = desc.id or '';
    if desc.kind == 'tp' or id:find('^Idle') or id:find('^TP') then return true; end
    return id == 'Resting' or id == 'PDT' or id == 'MDT' or id == 'Evasion' or id == 'Refresh';
end

-- LEVEL SYNC GEAR: for each exported set, your best gear at every lower level where your gear changes, so the file
-- switches by itself when you level sync, level up or prestige. Only the slots that differ are kept; weapons stay.
-- need = the highest level any piece in the set needs (below it the set can't be worn whole).
function actions.lv_need(assign)
    local n = 0;
    for k, c in pairs(assign or {}) do
        if k ~= 'main' and k ~= 'sub' and c and c.item then n = math.max(n, tonumber(c.item.level) or 0); end
    end
    return n;
end
-- The top level (75) and an export's full set: worked out at 75 when level sync gear is on, so the file keeps working
-- while you level up (your level now only picks which level version goes on)
function actions.max_level() return tonumber(data and data.bis_level) or 75; end
function actions.opt_full(job_id, desc, pins)
    if s.level_sets == false or desc.lockstyle then return optimize(job_id, desc, pins); end
    if job_level(job_id) >= actions.max_level() then return optimize(job_id, desc, pins); end
    -- the weapons stay the ones for your level now (level versions never swap weapons); the armor is the level 75 set
    local now = optimize(job_id, desc, pins);
    local p2 = {};
    for k, v in pairs(pins or {}) do p2[k] = v; end
    for _, k in ipairs({ 'main', 'sub' }) do
        local c = now[k];
        if c then p2[k] = { name = c.item.name, where = c.item.where }; elseif p2[k] == nil then p2[k] = false; end
    end
    actions.lvl_force = actions.max_level();
    local ok, a, b, c, d, e = pcall(optimize, job_id, desc, p2);
    actions.lvl_force = nil;
    if not ok then error(a); end
    return a, b, c, d, e;
end
-- The levels your gear for this job unlocks at (highest first): the only levels where a set can change
function actions.lv_breaks(job_id)
    local key = tostring(job_id) .. '|' .. tostring(ui.last_scan) .. '|' .. tostring(#owned);
    if actions.LVB_KEY == key then return actions.LVB; end
    local seen, list = {}, {};
    for _, it in ipairs(owned) do
        local lv = tonumber(it.level) or 0;
        if lv >= 1 and not seen[lv] and it.slots and it.slots ~= 0 and can_wear(it, job_id, 999, true) then
            seen[lv] = true;
            table.insert(list, lv);
        end
    end
    table.sort(list, function(a, b) return a > b; end);
    actions.LVB_KEY, actions.LVB = key, list;
    return list;
end
function actions.same_assign(a, b)
    for k, c in pairs(a) do if b[k] == nil or name_key(b[k].item.name) ~= name_key(c.item.name) then return false; end end
    for k in pairs(b) do if a[k] == nil then return false; end end
    return true;
end
-- Your level picks (made in the LEVEL preview): saved as 'JOB|Set@52'. For level x each slot takes the pick made at the
-- lowest level at or above x; base = the set's normal picks underneath.
function actions.level_pins(abbr, id, x, base)
    local out, at = {}, {};
    for k, v in pairs(base or {}) do out[k] = v; end
    local prefix = abbr .. '|' .. id .. '@';
    for key, picks in pairs(ui.pins or {}) do
        if type(key) == 'string' and type(picks) == 'table' and key:sub(1, #prefix) == prefix then
            local L = tonumber(key:sub(#prefix + 1));
            if L and L >= x then
                for slot, v in pairs(picks) do
                    if at[slot] == nil or L < at[slot] then at[slot], out[slot] = L, v; end
                end
            end
        end
    end
    return out;
end
-- The levels you made picks at for this set (highest first)
function actions.pick_levels(abbr, id)
    local prefix, list = abbr .. '|' .. id .. '@', {};
    for key, picks in pairs(ui.pins or {}) do
        if type(key) == 'string' and type(picks) == 'table' and next(picks) ~= nil and key:sub(1, #prefix) == prefix then
            local L = tonumber(key:sub(#prefix + 1));
            if L then table.insert(list, L); end
        end
    end
    table.sort(list, function(a, b) return a > b; end);
    return list;
end
-- The level the window previews (LEVEL < > in the set header), or nil = your own level
function actions.preview_level()
    local pv = ui.preview_lv;
    if pv == nil or ui.preview_job ~= ui.job then return nil; end
    if pv == job_level(ui.job) or pv > actions.max_level() then return nil; end
    return pv;
end
-- { need = n, list = { { need = n1, assign = slots that differ }, ... } } (need going down), or nil
-- In game: below the set's need, the first entry whose need is at or below your level goes on (else the last one).
function actions.level_variants(job_id, desc, pins, base)
    if s.level_sets == false or desc.lockstyle or desc.id == 'Leveling' or desc.id == 'Lockstyle' or base == nil then return nil; end
    local p2 = {};
    for k, v in pairs(pins or {}) do p2[k] = v; end
    p2.main, p2.sub = false, false;                                  -- (weapons: yours stay; a weapon swap would cost TP)
    local abbr = JOBS[job_id];
    local plv = actions.pick_levels(abbr, desc.id);                  -- levels you made picks at (they count at that level and below)
    local function pick_below(b)
        local r = (b > 30) and 30 or 0;                              -- (above 30 a set is never worn at 30 and below: Lv1-30 bonuses)
        for _, L in ipairs(plv) do if L < b then return math.max(L, r); end end
        return r;
    end
    local need = math.max(actions.lv_need(base), (plv[1] or 0) + 1, 31);
    local list, curneed = {}, need;
    local bc = covered_slots(base);
    local bps, seen = {}, {};
    for _, b in ipairs(actions.lv_breaks(job_id)) do if not seen[b] then seen[b] = true; table.insert(bps, b); end end
    for _, L in ipairs(plv) do                                       -- (a pick level L and L + 1: above L your pick doesn't count)
        for _, x in ipairs({ L, L + 1 }) do if not seen[x] then seen[x] = true; table.insert(bps, x); end end
    end
    for _, x in ipairs({ 30, 31 }) do if not seen[x] then seen[x] = true; table.insert(bps, x); end end
    table.sort(bps, function(x, y) return x > y; end);
    for _, b in ipairs(bps) do
        if b < curneed then
            local pb = actions.level_pins(abbr, desc.id, b, p2);
            pb.main, pb.sub = false, false;
            actions.lvl_cap, actions.lvl_force = b, actions.max_level();
            local ok, a = pcall(optimize, job_id, desc, pb);
            actions.lvl_cap, actions.lvl_force = nil, nil;
            if not ok or type(a) ~= 'table' then break; end
            curneed = math.max(actions.lv_need(a), pick_below(b) + 1);
            local diff, vc = {}, covered_slots(a);
            for _, def in ipairs(SLOTS) do
                local k = def.key;
                if k ~= 'main' and k ~= 'sub' and a[k] and not vc[k] then
                    if bc[k] or base[k] == nil or name_key(base[k].item.name) ~= name_key(a[k].item.name) then diff[k] = a[k]; end
                end
            end
            local last = list[#list];
            if last and actions.same_assign(last.assign, diff) then last.need = curneed;
            else table.insert(list, { need = curneed, assign = diff }); end
            if curneed <= 1 then break; end
        end
    end
    actions.lvl_cap = nil;
    if #list == 0 then return nil; end
    return { need = need, list = list };
end
-- Level 30 and below: a "Lv1-30" bonus (Eminence Robe Acc +50, Destrier Beret Refresh...) is worth what the normal
-- stat is worth in this set
actions.FOLD30 = { acc30 = { 'acc', 'racc', 'macc' }, str30 = { 'str' }, dex30 = { 'dex' }, vit30 = { 'vit' }, agi30 = { 'agi' },
    int30 = { 'int' }, mnd30 = { 'mnd' }, chr30 = { 'chr' }, move30 = { 'move' }, refresh30 = { 'refresh' }, regen30 = { 'regen' },
    reraise30 = { 'reraise' } };
function actions.fold30(w)
    local out = {};
    for k, v in pairs(w) do out[k] = v; end
    for k30, keys in pairs(actions.FOLD30) do
        local sum = 0;
        for _, k in ipairs(keys) do sum = sum + (tonumber(w[k]) or 0); end
        if sum ~= 0 then out[k30] = (tonumber(out[k30]) or 0) + sum; end
    end
    return out;
end
-- The entry's set name in the exported file
function actions.lv_name(name, e) return string.format('%s_Lv%d', name, e.need); end

-- Curated BiS (bis.lua) for this job + set: exact set / weaponskill first, then by WS stats, then the default WS.
curated_for = function(job_id, desc)
    local ref = BIS_REF[JOBS[job_id]];
    if ref == nil or desc == nil then return nil; end
    if ref[desc.id] then return ref[desc.id]; end
    if desc.kind == 'ws' and desc.ws then
        local mods = desc.ws.mods or {};
        local keys = {};
        for k, v in pairs(mods) do if v > 0 then table.insert(keys, k); end end
        if #keys >= 2 then
            for rk, rv in pairs(ref) do
                local combo = rk:match('^ws_both:(.+)$');
                if combo then
                    local need, all = {}, true;
                    for st in combo:gmatch('[^+]+') do need[#need + 1] = st; end
                    for _, st in ipairs(need) do if (mods[st] or 0) <= 0 then all = false; end end
                    if all and #need == #keys then return rv; end
                end
            end
        end
        table.sort(keys, function(a, b) return mods[a] > mods[b]; end);
        for _, k in ipairs(keys) do
            if ref['ws_stat:' .. k] then return ref['ws_stat:' .. k]; end
        end
        return ref['WS'];
    end
    return nil;
end

local bis_index, bis_index_pool = nil, nil;
local function find_item_by_name(name)
    local key = name_key(name);
    for _, it in ipairs(owned) do if name_key(it.name) == key then return it; end end
    if bis_index_pool ~= bis.pool then bis_index, bis_index_pool = nil, bis.pool; end
    if bis_index == nil and bis.done then
        bis_index = {};
        for _, it in ipairs(bis.pool) do bis_index[name_key(it.name)] = bis_index[name_key(it.name)] or it; end
    end
    return bis_index and bis_index[key] or nil;
end

local function bis_for(job_id, desc)
    if desc == nil then return nil; end
    local curated = curated_for(job_id, desc) or desc.fixed;
    local bis_range = desc.bis_range or desc.range_weapon;          -- BRD: Gjallarhorn is the BiS instrument
    local bis_ammo = desc.bis_ammo or desc.ammo_item;               -- NIN: Yoru Shuriken outside weaponskills
    if bis_range or bis_ammo then
        local merged = {};
        for k, v in pairs(curated or {}) do merged[k] = v; end
        if bis_range then merged.range = bis_range; end
        if bis_ammo then merged.ammo = bis_ammo; end
        curated = merged;
    end
    if not bis.done and curated == nil then return nil; end
    local key = JOBS[job_id] .. '|' .. desc.id .. '|' .. tostring(dw_active(job_id)) .. '|' .. ui.last_scan;
    local hit = bis.cache[key];
    if hit == nil then
        -- The same list for everyone: reference items with their base stats (Adept pieces with their full augment).
        -- Your own pieces and their augments are NOT used here, so Best in Slot doesn't depend on who looks at it.
        local pool = {};
        for _, it in ipairs(bis.pool) do table.insert(pool, it); end
        local assign = {};
        if bis.done then assign = optimize(job_id, desc, nil, pool); end
        -- Your reference sets (bis.lua) win for every slot they list
        local w, caps = weights_for(job_id, desc), desc.caps or {};
        local active = {};
        for _, def in ipairs(active_slots(desc, true)) do active[def.key] = true; end
        for slot, iname in pairs(curated or {}) do
          if active[slot] then
            local it = nil;
            local names = type(iname) == 'table' and iname or { iname };
            for _, n in ipairs(names) do it = it or find_item_by_name(n); end
            iname = names[1];
            if it == nil then
                it = { name = iname, where = 'BiS', stats = {}, base = {}, aug = {}, unknown = {}, augmented = false, slots = 0 };
            end
            assign[slot] = { idx = -1, item = it, score = score_of(it.stats or {}, w), curated = true };
          end
        end
        -- A piece you listed can't also be filled in automatically in another slot (no ring or earring twice)
        do
            local listed = {};
            -- (an item's no_stack partner counts as the same piece: a listed Brutal Earring +1 blocks a plain one)
            for slot, c in pairs(assign) do
                if c.curated then
                    listed[name_key(c.item.name)] = slot;
                    local f = actions.stack_family(c.item.name);
                    if f then listed['family:' .. f] = slot; end
                end
            end
            for slot, c in pairs(assign) do
                local f = actions.stack_family(c.item.name);
                local at = listed[name_key(c.item.name)] or (f and listed['family:' .. f]);
                if not c.curated and at and at ~= slot then assign[slot] = nil; end
            end
        end
        -- Your explicit rules (data.lua: Fotia on fTP-replicating WS, STR rings, Boost gloves...) apply to the BiS view too
        local taken = {};
        for _, pname in ipairs(preferred_for(job_id, desc)) do
            local it = find_item_by_name(pname);
            -- only pieces this job can wear (Pinnacle only for its jobs, never for THF...)
            if it and it.slots and it.slots ~= 0 and (it.jobs == nil or can_wear(it, job_id, 99, false)) then
                for _, def in ipairs(active_slots(desc, true)) do
                    if active[def.key] and not taken[def.key] and bit.band(it.slots, def.mask) ~= 0 then
                        assign[def.key] = { idx = -1, item = it, score = score_of(it.stats or {}, w), curated = true };
                        taken[def.key] = true;
                        break;
                    end
                end
            end
        end
        hit = { assign = assign, total = set_score(assign, w, caps), curated = curated ~= nil };
        if bis.done then bis.cache[key] = hit; end
    end
    return hit;
end

local function recompute()
    if data == nil then return; end
    ui.sets = build_sets(ui.job);
    if ui.set_idx > #ui.sets then ui.set_idx = 1; end
    ui.desc = ui.sets[ui.set_idx];
    if ui.desc == nil then ui.result, ui.full = {}, {}; ui.dirty = false; return; end
    ui.ctx = JOBS[ui.job] .. '|' .. ui.desc.id;
    if ui.desc.crafting then ui.ctx = (ui.desc.id == 'Crafting') and actions.craft_ctx() or ('ALL|' .. ui.desc.id); end
    ui.pins[ui.ctx] = ui.pins[ui.ctx] or {};
    local pv = actions.preview_level();
    local d0 = ui.desc;
    if pv and not (d0.crafting or d0.lockstyle or d0.leveling or d0.dwpair or d0.info or d0.id == 'Leveling') then
        -- LEVEL preview: the set at that level (weapons stay as they are); picks you make now are saved for this level
        local base_ctx = ui.ctx;
        ui.ctx = base_ctx .. '@' .. pv;
        ui.pins[ui.ctx] = ui.pins[ui.ctx] or {};
        local pb = actions.level_pins(JOBS[ui.job], d0.id, pv, ui.pins[base_ctx]);
        pb.main, pb.sub = false, false;
        actions.lvl_cap, actions.lvl_force = pv, actions.max_level();
        local ok, a, b, c, d, e = pcall(optimize, ui.job, d0, pb);
        actions.lvl_cap, actions.lvl_force = nil, nil;
        if ok then ui.result, ui.total, ui.full, ui.weights, ui.forced = a, b, c, d, e;
        else ui.result, ui.total, ui.full, ui.weights, ui.forced = {}, 0, {}, {}, {}; end
        ui.previewing = pv;
    else
        ui.previewing = nil;
        ui.result, ui.total, ui.full, ui.weights, ui.forced = optimize(ui.job, ui.desc, ui.pins[ui.ctx]);
    end
    ui.bis = bis_for(ui.job, ui.desc);
    ui.dirty = false;
end

----------------------------------------------------------------------------------------------------
-- XML export (LegacyAC format: Ashita/config/LegacyAC/CharacterName_JOB.xml)
----------------------------------------------------------------------------------------------------
local function xml_escape(str)
    return (tostring(str):gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('"', '&quot;'));
end

local function set_xml_lines(out, ind, name, assign)
    table.insert(out, string.format('%s<set name="%s">', ind, xml_escape(name)));
    local covered = covered_slots(assign);
    for _, def in ipairs(SLOTS) do
        local c = assign[def.key];
        if covered[def.key] then
            table.insert(out, string.format('%s    <%s>displaced</%s>', ind, def.tag, def.tag));
        elseif c then
            table.insert(out, string.format('%s    <%s>%s</%s>', ind, def.tag, xml_escape(c.item.name), def.tag));
        end
    end
    table.insert(out, ind .. '</set>');
end

local function equip_set(name)
    return function(out, ind)
        table.insert(out, string.format('%s<equip set="%s" />', ind, xml_escape(name)));
        -- Level sync (or still leveling): below the level this set needs, your best gear for your level on top
        local lvs = actions.wlv and actions.wlv[name];
        if lvs then
            local br = {};
            for i = #lvs.list, 1, -1 do
                local below = (i == 1) and lvs.need or lvs.list[i - 1].need;
                local nm = actions.lv_name(name, lvs.list[i]);
                table.insert(br, { cond = string.format('p_joblevel="<%d"', below),
                    body = function(o2, i2) table.insert(o2, string.format('%s<equip set="%s" />', i2, xml_escape(nm))); end });
            end
            actions.emit_chain(out, ind, br, nil);              -- (emit_chain is defined below: reached through actions)
        end
        -- The set's weapons only when the subjob isn't NIN/DNC (dual wield: the pair or your own weapons)
        if actions.wsplit and actions.wsplit[name] then
            -- /dw ON: the dual-wield weapons stay, whatever the set; otherwise the set's own weapons
            local i2 = ind;
            local lk = false;                                    -- (a weapon set (/greataxe...) on: its weapons stay)
            for _, w in ipairs(actions.wlk or {}) do
                local tg = lk and 'elseif' or 'if';
                table.insert(out, string.format('%s<%s advanced="$WSet=%s"><equip set="%s" /></%s>', ind, tg, w[1], w[1], tg));
                lk = true;
            end
            if actions.wdw then
                local tg = lk and 'elseif' or 'if';
                table.insert(out, string.format('%s<%s advanced="$DW=on"><equip set="DW" /></%s>', ind, tg, tg));
                if actions.wdw_auto then
                    table.insert(out, string.format('%s<elseif advanced="$DW=auto" p_subjob="NIN|DNC"><equip set="DW" /></elseif>', ind));
                end
                lk = true;
            end
            if lk then
                table.insert(out, ind .. '<else>');
                i2 = ind .. '    ';
            end
            if actions.wpair then
                table.insert(out, string.format('%s<if p_subjob="%s"><equip set="%s_Weapons" /></if>', i2,
                    xml_escape('!NIN&!DNC'), xml_escape(name)));
                table.insert(out, string.format('%s<else><equip set="DualWieldWeapons" /></else>', i2));
            else
                table.insert(out, string.format('%s<equip set="%s_Weapons" />', i2, xml_escape(name)));
            end
            if lk then table.insert(out, ind .. '</else>'); end
        end
        -- Level 30 and below (natural or level sync): your leveling gear on top of this set too
        if actions.wlevel and name ~= 'Leveling' then
            table.insert(out, string.format('%s<if p_joblevel="<31" advanced="$Leveling=on"><equip set="Leveling" /></if>', ind));
        end
    end;
end

-- SMN: the summoned avatar's own idle set (data.sets X.avatars), for the sets this export has: { {name, set} ... }
function actions.avatar_sets(have)
    local out = {};
    for id, def in pairs(data.sets or {}) do
        if def.avatars and have[id] then
            for _, n in ipairs(def.avatars) do table.insert(out, { n, id }); end
        end
    end
    table.sort(out, function(a, b) return a[1] < b[1]; end);
    return out;
end

-- Exports: every ring / earring stays on ONE side in every set. The side is the one it has in Idle, then TP, then the
-- first set it is in. A set where a piece sits on the other side gets its two rings (earrings) swapped; when both
-- pieces want the same side, the one decided first wins. Two of the same piece (Terra's Earring x2) are left as they are.
actions.PAIRS = { { 'ring1', 'ring2' }, { 'ear1', 'ear2' } };
function actions.pair_sides(built)
    local order = {};
    for _, b in ipairs(built) do if b.desc.id == 'Idle' then table.insert(order, b); end end
    for _, b in ipairs(built) do if b.desc.kind == 'tp' and b.desc.id ~= 'Idle' then table.insert(order, b); end end
    for _, b in ipairs(built) do if b.desc.id ~= 'Idle' and b.desc.kind ~= 'tp' then table.insert(order, b); end end
    local side, rank, n = {}, {}, 0;
    local function nm(c) return c and c.item and name_key(c.item.name) or nil; end
    for _, b in ipairs(order) do
        for _, pr in ipairs(actions.PAIRS) do
            local x, y = nm(b.assign[pr[1]]), nm(b.assign[pr[2]]);
            if x and x ~= y and side[x] == nil then n = n + 1; side[x], rank[x] = pr[1], n; end
            if y and y ~= x and side[y] == nil then n = n + 1; side[y], rank[y] = pr[2], n; end
        end
    end
    local function fix(a)
        for _, pr in ipairs(actions.PAIRS) do
            local A, B = pr[1], pr[2];
            local x, y = nm(a[A]), nm(a[B]);
            if x ~= y then
                local wx = x and side[x] == B;                       -- x sits on A but belongs on B
                local wy = y and side[y] == A;
                local swap = false;
                if wx and wy then swap = true;
                elseif wx and not y then swap = true;
                elseif wy and not x then swap = true;
                elseif wx then swap = (rank[x] or 1e9) < (rank[y] or 1e9);
                elseif wy then swap = (rank[y] or 1e9) < (rank[x] or 1e9); end
                if swap then a[A], a[B] = a[B], a[A]; end
            end
        end
    end
    for _, b in ipairs(built) do
        fix(b.assign);
        -- the level sync versions: the whole set at that level, sides fixed, then only what differs from the base again
        for _, e in ipairs((b.lv and b.lv.list) or {}) do
            local full = {};
            for k, c in pairs(b.assign) do full[k] = c; end
            for k, c in pairs(e.assign) do full[k] = c; end
            fix(full);
            local diff = {};
            for k, c in pairs(full) do
                if k ~= 'main' and k ~= 'sub' and (e.assign[k] ~= nil or nm(b.assign[k]) ~= nm(c)) then diff[k] = c; end
            end
            for _, pr in ipairs(actions.PAIRS) do                       -- (a pair touched: both sides go in, so nothing is left behind)
                if diff[pr[1]] or diff[pr[2]] then diff[pr[1]], diff[pr[2]] = full[pr[1]], full[pr[2]]; end
            end
            e.assign = diff;
        end
    end
end

-- data.ja_sets / data.spell_sets entries are { name, set } or just 'Name' when the set has the same name
local function name_set_pair(p)
    if type(p) == 'table' then return p; end
    return { p, p };
end

-- Spells with their own midcast set (data.spell_sets), limited to the sets this export contains
local function spell_set_list(have, abbr)
    local list = {};
    for _, e in ipairs(data.spell_sets or {}) do
        local p = name_set_pair(e);
        if have[p[2]] and (type(e) ~= 'table' or e.jobs == nil or in_list(e.jobs, abbr)) then table.insert(list, p); end
    end
    return list;
end

-- Late Cure (data.late_cure): the Fast Cast % your Cure precast set gives (Fast Cast + Cure spellcasting time, max 80),
-- so the export knows how long a Cure takes. nil = this job doesn't use it (or has no Cure set).
function actions.late_cure_fc(abbr, built, have)
    if not ((data.late_cure or {})[abbr] and have.Cure) then return nil; end
    local pre = have.Precast_Cure and 'Precast_Cure' or (have.Precast and 'Precast' or nil);
    local fc = 0;
    for _, b in ipairs(built) do
        if pre and b.desc.name == pre then
            for _, c in pairs(b.assign) do
                local st = (c.item and c.item.stats) or {};
                fc = fc + (st.fc or 0) + (st.curect or 0);
            end
        end
    end
    return math.min(80, math.floor(fc));
end

-- A job's base set for spells / abilities (data.midcast_base, data.ability_base) if this export contains it
local function job_base(map, abbr, have)
    local name = (map or {})[abbr];
    return (name and have[name]) and name or nil;
end

-- branches: { { cond = 'attr="value"', body = fn }, ... }; default: fn or nil
-- Job abilities that wear their own set (data.ja_sets), limited to the sets this export contains
local function ja_list(built)
    local present, abbr = {}, nil;
    for _, b in ipairs(built) do present[b.desc.name] = true; abbr = abbr or b.desc.abbr; end
    local list = {};
    for _, e in ipairs(data.ja_sets or {}) do
        local p = name_set_pair(e);
        -- an entry with jobs = { ... } only belongs to those jobs (WHM Devotion / Martyr, GEO Life Cycle)
        local job_ok = type(e) ~= 'table' or e.jobs == nil or abbr == nil or in_list(e.jobs, abbr);
        if present[p[2]] and job_ok then table.insert(list, p); end
    end
    return list;
end

local function emit_chain(out, ind, branches, default)
    for i, b in ipairs(branches) do
        local tag = (i == 1) and 'if' or 'elseif';
        if b.comment then table.insert(out, string.format('%s<!-- %s -->', ind, xml_escape(b.comment))); end
        table.insert(out, string.format('%s<%s %s>', ind, tag, b.cond));
        b.body(out, ind .. '    ');
        table.insert(out, string.format('%s</%s>', ind, tag));
    end
    if default then
        if #branches == 0 then
            default(out, ind);
        else
            table.insert(out, ind .. '<else>');
            default(out, ind .. '    ');
            table.insert(out, ind .. '</else>');
        end
    end
end

actions.emit_chain = emit_chain;                                    -- (for equip_set above it: level sync versions)
local function attr(name, value) return string.format('%s="%s"', name, xml_escape(value)); end

-- Obi block: equips the matching elemental obi on weather, day or storm buff
local function owned_obis()
    -- name exactly as the piece you own spells it (the server writes "Hachirin-no-obi"), so every export can equip it
    local have = {};
    for _, item in ipairs(owned) do have[item.name:lower()] = { where = item.where, name = item.name }; end
    local result = {};
    for element, o in pairs(data.obis or {}) do
        local mine = have[o.obi:lower()];
        if mine == nil and data.obi_all then mine = have[data.obi_all:lower()]; end   -- Hachirin-no-Obi: every element
        if mine then result[element] = { name = mine.name, storm = o.storm, where = mine.where }; end
    end
    return result;
end

local function obi_block(obis, only)
    return function(out, ind)
        local elements = {};
        for e in pairs(obis) do if only == nil or only == e then table.insert(elements, e); end end
        table.sort(elements);
        if #elements == 0 then return; end
        table.insert(out, ind .. '<!-- Elemental obi: weather, day, or storm buff matches the spell element -->');
        for _, e in ipairs(elements) do
            local o = obis[e];
            local put = function(o2, i2)
                table.insert(o2, string.format('%s<equip><waist>%s</waist></equip>', i2, xml_escape(o.name)));
            end;
            table.insert(out, string.format('%s<if %s>', ind, attr('ad_element', e)));
            -- Weather element first (the check that works in LegacyAC), then the storm spell (as a buff, and by the raw
            -- weather name: Voidstorm doesn't always resolve through e_weatherelement), then the day
            emit_chain(out, ind .. '    ', {
                { cond = 'advanced="%ad_element=%e_weatherelement"', body = put },
                { cond = attr('buffactive', o.storm), body = put },
                { cond = attr('e_weather', o.storm), body = put },
                { cond = attr('e_weather', e:sub(1, 1):upper() .. e:sub(2) .. ' Storm'), body = put },   -- "Dark Storm"
                { cond = attr('e_dayelement', e), body = put },
            }, nil);
            table.insert(out, ind .. '</if>');
        end
    end;
end

local function with_obi(set_name, obis, only)
    local eq, ob = equip_set(set_name), obi_block(obis, only);
    return function(out, ind) eq(out, ind); ob(out, ind); end;
end

-- BRD: song types whose own instrument gives a bigger bonus (data.song_instruments): for each, the instrument you own
-- with the biggest bonus ("All songs" counts too), when it beats the instrument already in that song's set.
-- Returns { { pat = '*Minuet*', name = 'Cornette' }, ... }; none with "Swap weapons" off.
function actions.song_instruments(job_id, built, have)
    local abbr, out = JOBS[job_id], {};
    if not (data.keep_range_songs or {})[abbr] or not actions.weapon_swap(abbr) then return out; end
    local lvl = job_level(job_id);
    local function usable(it)
        local only = ui.job_restrict[it.name:lower()];
        local job_ok = only and in_list(only, abbr) or (not only and bit.band(it.jobs, bit.lshift(1, job_id)) ~= 0);
        return INSTRUMENTS[it.skill] and job_ok and (s.ignore_level or it.level <= lvl);
    end
    local function bonus(st, key) st = st or {}; return (st[key] or 0) + (st.sg_all or 0); end
    local range_of = {};
    for _, b in ipairs(built) do range_of[b.desc.name] = b.assign.range and b.assign.range.item or false; end
    local R, sets = data.rules or {}, spell_set_list(have, abbr);
    for _, f in ipairs(data.song_instruments or {}) do
        local key, pat = f[1], f[2];
        local best, bv = nil, 0;
        for _, it in ipairs(owned) do
            if usable(it) and bonus(it.stats, key) > 0 then
                local v = bonus(it.stats, key) + it.level * 0.0001;         -- ties: the higher level one
                if v > bv then best, bv = it, v; end
            end
        end
        if best then
            -- the set this song wears: its own (Ballad, Lullaby / Finale) or Songs - Buff / Debuff
            local word, set = pat:gsub('%*', ''):lower(), nil;
            for _, p in ipairs(sets) do
                if set == nil and p[1]:lower():find(word, 1, true) then set = p[2]; end
            end
            if set == nil then
                local deb = (R.song_debuff or ''):lower():find(word, 1, true) ~= nil;
                if deb then set = have.Songs_Debuff and 'Songs_Debuff' or 'Songs_Buff';
                else set = have.Songs_Buff and 'Songs_Buff' or 'Songs_Debuff'; end
            end
            local cur = range_of[set];
            if not (cur and cur.name == best.name) and bonus(best.stats, key) > bonus(cur and cur.stats, key) then
                table.insert(out, { pat = pat, name = best.name });
            end
        end
    end
    return out;
end
-- LegacyAC: the song type's instrument on top of the song set
function actions.song_inst_xml(list)
    return function(out, ind)
        local br = {};
        for _, si in ipairs(list) do
            table.insert(br, { cond = attr('ad_name', si.pat), body = function(o2, i2)
                table.insert(o2, string.format('%s<equip><range>%s</range></equip>', i2, xml_escape(si.name)));
            end });
        end
        emit_chain(out, ind, br, nil);
    end;
end

-- ws_only names ("Upheaval") -> weaponskill ids, so rules work in any client language
local function ws_ids_for(names)
    local ids = {};
    for _, n in ipairs(names or {}) do
        for _, ws in ipairs(data.weaponskills) do
            if ws.id and ws.name:lower() == n:lower() then table.insert(ids, ws.id); end
        end
    end
    return ids;
end

-- Jobs that shoot while engaged (RNG, COR: shots can fire on their own, with no swap): engaged = the Midshot set (TP set with /NIN or /DNC)
actions.SHOOT_ENGAGED = { RNG = true, COR = true };

-- RNG shoots a bow or a gun: the gun's name tells the exports which Preshot / Midshot set to use
local function gun_name_for(abbr)
    local rw = (data.ranged_weapons or {})[abbr];
    if rw and rw.Archery and rw.Marksmanship then return rw.Marksmanship; end
    return nil;
end

local function build_full_xml(job_id)
    local abbr = JOBS[job_id];
    local descs = actions.export_sets(job_id);
    local built, have = {}, {};
    for _, desc in ipairs(descs) do
        local pins = ui.pins[abbr .. '|' .. desc.id] or {};
        local assign = actions.opt_full(job_id, desc, pins);
        if next(assign) ~= nil and not actions.tod_same(desc, assign, built) then
            table.insert(built, { desc = desc, assign = assign, lv = actions.level_variants(job_id, desc, ui.pins[abbr .. '|' .. desc.id] or {}, assign) });
            have[desc.name] = desc;
        end
    end
    actions.pair_sides(built);                                       -- (rings / earrings on one side in every set)

    local R = data.rules or {};
    local obis = owned_obis();
    local sblock = actions.song_inst_xml(actions.song_instruments(job_id, built, have));
    local jugs = (abbr == 'BST') and actions.owned_jugs(job_id) or {};
    have.__jugs = #jugs > 0;
    have.__shoot = (actions.SHOOT_ENGAGED[abbr] and have.Midshot) and true or nil;   -- RNG: Midshot when engaged
    have.__lockcmd = ((data.tp_lock_jobs or {})[abbr]) and 'tp' or 'dw';            -- the weapon lock's command
    have.__nohybrid = (data.engaged_dw or {})[abbr] == true;   -- PLD: no /hybrid (TP - Engaged is automatic)
    local out = {};
    local function add(line) table.insert(out, line); end

    add('<ashitacast>');
    add(string.format('    <!-- Generated by YunaGearOpt %s for %s (%s) on %s from the gear you own. -->',
        addon.version, player_name(), abbr, os.date('%Y-%m-%d %H:%M')));
    -- When the server is slow the game resends spells/abilities; without this LegacyAC redoes every swap for each
    -- resend, which slows the server more (lag that snowballs with bots like Sidekick that act nonstop)
    add('    <settings>');
    add('        <blockresends>true</blockresends>');
    add('    </settings>');
    add('    <!-- Commands: /pdt /mdt /hybrid toggle defensive modes, /idle puts them back to normal, /mb toggles magic burst, /th toggles Treasure Hunter. -->');
    if abbr == 'PUP' then add('    <!-- PUP: while the automaton is out you wear its gear; /petranged switches tank / ranged gear. -->'); end
    add('    <!-- /warp: uses a Scroll of Instant Warp if you have one, otherwise equips and uses your Warp Ring. -->');
    add('    <!-- Any set can also be forced with: /la set SetName 60 -->');
    local prc = data.phalanx_received;
    if prc and have[prc.set] then
        add('    <!-- Phalanx cast on you: keep YunaGearOpt loaded and it puts on ' .. prc.set .. ' for a few seconds (/la set). -->');
    end
    if have.Lockstyle then
        add('    <!-- Lockstyle: keep YunaGearOpt loaded and it locks your Lockstyle look on after login / job change (/ygo lockstyle). -->');
    end
    -- Remember which jobs' XML has the Phalanx-received set, so the addon only sends /la set for those
    local list = {};
    for j in (s.xml_phalanx or ''):gmatch('[^,]+') do if j ~= abbr then table.insert(list, j); end end
    if prc and have[prc.set] then table.insert(list, abbr); end
    s.xml_phalanx = table.concat(list, ',');
    settings.save();
    add('');
    add('    <sets>');
    -- Weapons: a set's main/sub go in "<set>_Weapons", put on only when the subjob isn't NIN/DNC (equip_set);
    -- with /NIN or /DNC the job's dual-wield pair (DualWieldWeapons) goes on instead, if you picked one
    actions.wsplit = {};
    actions.wlv = {};                                     -- level sync sets: set name -> { need, list }
    actions.wpair = nil;
    actions.wdw = have.DW and true or nil;                -- /dw locks the weapons: set weapons only while it's off
    actions.wlk = actions.wlocks(have);                   -- weapon sets (/greataxe...): the same, while one is on
    if #actions.wlk == 0 then actions.wlk = nil; end
    actions.wdw_auto = (have.DW and have.__lockcmd == 'dw') and true or nil;   -- (DW var 'auto': on with /NIN or /DNC)
    actions.wlevel = have.Leveling and true or nil;       -- level 30 and below: the Leveling set on top of every set
    local mage = in_list(data.weapon_jobs, abbr);
    local pair = (s.weapon_mode == 1) and actions.dw_pair(abbr) or nil;
    if pair then
        local a = {};
        for k, v in pairs(pair) do a[k] = { item = { name = v } }; end
        add('        <!-- Dual-wield weapons: worn instead of a set\'s weapons while subbing NIN or DNC -->');
        set_xml_lines(out, '        ', 'DualWieldWeapons', a);
        actions.wpair = true;
    end
    for _, b in ipairs(built) do
        add(string.format('        <!-- %s -->', xml_escape(b.desc.label)));
        local a = b.assign;
        -- Set weapons give way to the /NIN /DNC pair only when you picked one; with nothing picked, sets swap weapons as usual
        if ((s.weapon_mode == 1 and pair) or actions.wdw or actions.wlk) and b.desc.id ~= 'DW' and not b.desc.wlock and (a.main or a.sub) then
            local rest, wpn = {}, {};
            for k, v in pairs(a) do
                if k == 'main' or k == 'sub' then wpn[k] = v; else rest[k] = v; end
            end
            set_xml_lines(out, '        ', b.desc.name, rest);
            set_xml_lines(out, '        ', b.desc.name .. '_Weapons', wpn);
            actions.wsplit[b.desc.name] = true;
        else
            set_xml_lines(out, '        ', b.desc.name, b.assign);
        end
        if b.lv then                                     -- level sync: your best gear below the level this set needs
            for _, e in ipairs(b.lv.list) do
                add(string.format('        <!-- %s: level %d to %d -->', xml_escape(b.desc.label), e.need, b.lv.need - 1));
                set_xml_lines(out, '        ', actions.lv_name(b.desc.name, e), e.assign);
            end
            actions.wlv[b.desc.name] = b.lv;
        end
    end
    add('    </sets>');
    add('');

    -- Variables + toggle commands
    add('    <variables>');
    add('        <var name="Mode">normal</var>');
    add('        <var name="MB">off</var>');
    add('        <var name="TH">off</var>');
    if have.Refresh then add('        <var name="Refresh">off</var>'); end
    if have.Learn then add('        <var name="Learn">off</var>'); end
    if have.DW then add('        <var name="DW">' .. ((have.__lockcmd == 'dw') and 'auto' or 'off') .. '</var>'); end   -- (auto: on with /NIN or /DNC)
    if #actions.wlocks(have) > 0 then add('        <var name="WSet">none</var>'); end   -- (the weapon set that is on)
    if have.Leveling then add('        <var name="Leveling">on</var>'); end
    if #jugs > 0 then
        add('        <var name="Jug">' .. actions.jug_idx('cb', jugs) .. '</var>');
        add('        <var name="Loyal">' .. actions.jug_idx('bl', jugs) .. '</var>');
    end
    add('    </variables>');
    add('');
    add('    <inputcommands>');
    local function toggle(cmd, var, on, label)
        add(string.format('        <cmd input="%s">', cmd));
        add(string.format('            <if advanced="$%s=%s">', var, on));
        add(string.format('                <setvar name="%s" value="%s" />', var, (var == 'Mode') and 'normal' or 'off'));
        add(string.format('                <addtochat color="167">%s: OFF</addtochat>', label));
        add('            </if>');
        add('            <else>');
        add(string.format('                <setvar name="%s" value="%s" />', var, on));
        add(string.format('                <addtochat color="158">%s: ON</addtochat>', label));
        add('            </else>');
        add('            <doidlegear />');
        add('        </cmd>');
    end
    if have.PDT then toggle('/pdt', 'Mode', 'pdt', 'PDT mode'); end
    if have.MDT then toggle('/mdt', 'Mode', 'mdt', 'MDT mode'); end
    if have.TP_Hybrid and not have.__nohybrid then toggle('/hybrid', 'Mode', 'hybrid', 'Hybrid TP mode'); end
    if have.TP_Acc then toggle('/acc', 'Mode', 'acc', 'Accuracy TP mode'); end
    if have.TP_Pet then toggle('/petonly', 'Mode', 'petonly', 'Pet fights (pet gear when engaged)'); end
    if have.Evasion then toggle('/eva', 'Mode', 'eva', 'Evasion mode'); end
    if have.Nuke_MB then toggle('/mb', 'MB', 'on', 'Magic Burst'); end
    if have.TH then toggle('/th', 'TH', 'on', 'Treasure Hunter'); end
    if have.Refresh then toggle('/refresh', 'Refresh', 'on', 'Refresh idle'); end
    if have.Regain then toggle('/regain', 'Regain', 'on', 'Regain set'); toggle('/reg', 'Regain', 'on', 'Regain set'); end
    if have.Learn then toggle('/learn', 'Learn', 'on', 'Blue magic learning (AF hands)'); end
    if have.DW and have.__lockcmd == 'dw' then                       -- /dw: on by itself with /NIN or /DNC until you switch it
        add('        <cmd input="/dw">');
        add('            <if advanced="$DW=on"><setvar name="DW" value="off" /><addtochat color="167">Locked weapons: OFF</addtochat></if>');
        add('            <elseif advanced="$DW=auto" p_subjob="NIN|DNC"><setvar name="DW" value="off" /><addtochat color="167">Locked weapons: OFF</addtochat></elseif>');
        add('            <else><setvar name="DW" value="on" />' .. ((#actions.wlocks(have) > 0) and '<setvar name="WSet" value="none" />' or '')
            .. '<addtochat color="158">Locked weapons: ON</addtochat></else>');
        add('            <doidlegear />');
        add('        </cmd>');
    elseif have.DW then toggle('/' .. (have.__lockcmd or 'dw'), 'DW', 'on', 'Locked weapons'); end
    -- Weapon sets: /greataxe, /greatsword... put that set's weapons on and keep them; again = weapons free. /weapons: the next one
    local wl = actions.wlocks(have);
    for _, w in ipairs(wl) do
        add('        <cmd input="/' .. w[2] .. '">');
        add(string.format('            <if advanced="$WSet=%s"><setvar name="WSet" value="none" /><addtochat color="167">Weapons: %s OFF</addtochat></if>', w[1], xml_escape(w[3])));
        add(string.format('            <else><setvar name="WSet" value="%s" /><addtochat color="158">Weapons: %s</addtochat></else>', w[1], xml_escape(w[3])));
        add('            <doidlegear />');
        add('        </cmd>');
    end
    if #wl > 0 then
        add('        <cmd input="/weapons">');
        for i, w in ipairs(wl) do
            local nx = wl[i + 1];
            local tg = (i == 1) and 'if' or 'elseif';
            if nx then
                add(string.format('            <%s advanced="$WSet=%s"><setvar name="WSet" value="%s" /><addtochat color="158">Weapons: %s</addtochat></%s>', tg, w[1], nx[1], xml_escape(nx[3]), tg));
            else
                add(string.format('            <%s advanced="$WSet=%s"><setvar name="WSet" value="none" /><addtochat color="167">Weapons: free</addtochat></%s>', tg, w[1], tg));
            end
        end
        add(string.format('            <else><setvar name="WSet" value="%s" /><addtochat color="158">Weapons: %s</addtochat></else>', wl[1][1], xml_escape(wl[1][3])));
        add('            <doidlegear />');
        add('        </cmd>');
    end
    if have.Leveling then toggle('/leveling', 'Leveling', 'on', 'Leveling gear (level 30 and below)'); end
    if have.PetRanged and have.PetTank then toggle('/petranged', 'PetRanged', 'on', 'Automaton ranged gear (off = tank gear)'); end
    -- BST /jug: the next jug pet you own for Call Beast; /loyaljug the same for Bestial Loyalty
    if #jugs > 0 then
        for _, jv in ipairs({ { '/jug', 'Jug', 'Call Beast jug: ' }, { '/loyaljug', 'Loyal', 'Bestial Loyalty jug: ' } }) do
            add('        <cmd input="' .. jv[1] .. '">');
            local chain = {};
            local idx = {};                                          -- (Call Beast: never Sun Water / Fun Dip)
            for i, n in ipairs(jugs) do if jv[2] ~= 'Jug' or not actions.jug_skip(n) then table.insert(idx, i); end end
            if #idx == 0 then idx = { 0 }; end
            for k, i in ipairs(idx) do
                local nxt = idx[(k % #idx) + 1];
                if nxt == 0 then break; end
                table.insert(chain, { cond = attr('advanced', '$' .. jv[2] .. '=' .. i), body = function(o, ind)
                    table.insert(o, string.format('%s<setvar name="%s" value="%d" />', ind, jv[2], nxt));
                    table.insert(o, string.format('%s<addtochat color="158">%s%s</addtochat>', ind, jv[3], xml_escape(jugs[nxt])));
                end });
            end
            emit_chain(out, '            ', chain, nil);
            add('        </cmd>');
        end
    end
    -- /idle: every mode back to normal (no PDT / MDT / Hybrid / Refresh)
    add('        <cmd input="/idle">');
    add('            <setvar name="Mode" value="normal" />');
    if have.Refresh then add('            <setvar name="Refresh" value="off" />'); end
    add('            <addtochat color="158">Mode: normal</addtochat>');
    add('            <doidlegear />');
    add('        </cmd>');
    -- EXP rings and the Sprout Beret: equip, wait, use (YunaGearOpt does it; the gear stays put meanwhile)
    for _, k in ipairs({ 'echad', 'empress', 'emperor', 'anniversary', 'decennial', 'sprout' }) do
        add(string.format('        <cmd input="/%s">', k));
        add('            <gearlock length="14" />');
        add(string.format('            <command>/ygo exp %s</command>', k));
        add('        </cmd>');
    end
    -- /warp: Instant Warp scroll if you have one, otherwise Warp Ring (needs the YunaGearOpt addon loaded)
    add('        <cmd input="/warp">');
    add('            <gearlock length="25" />');
    add('            <command>/ygo warp</command>');
    add('        </cmd>');
    add('    </inputcommands>');
    add('');

    -- Idle / engaged / resting
    add('    <idlegear>');
    local engaged = {};
    if have.PDT then table.insert(engaged, { cond = 'advanced="$Mode=pdt"', body = equip_set('PDT') }); end
    if have.MDT then table.insert(engaged, { cond = 'advanced="$Mode=mdt"', body = equip_set('MDT') }); end
    if have.TP_Hybrid and not have.__nohybrid then table.insert(engaged, { cond = 'advanced="$Mode=hybrid"', body = equip_set('TP_Hybrid') }); end
    if have.TP_Acc then table.insert(engaged, { cond = 'advanced="$Mode=acc"', body = equip_set('TP_Acc') }); end
    if have.TP_Pet then table.insert(engaged, { cond = 'advanced="$Mode=petonly"', body = equip_set('TP_Pet') }); end
    if have.Evasion then table.insert(engaged, { cond = 'advanced="$Mode=eva"', body = equip_set('Evasion') }); end
    local tp_body = have.TP and equip_set('TP') or (have.Idle and equip_set('Idle'));
    -- PLD: tanks in TP_Hybrid ("TP - Engaged"); with /NIN or /DNC it wears TP ("TP - Offense") and the weapon pair
    if (data.engaged_dw or {})[abbr] and have.TP_Hybrid then
        local offense = tp_body;
        tp_body = function(o, i)
            emit_chain(o, i, { { cond = attr('p_subjob', 'NIN|DNC'), body = function(o2, i2)
                if offense then offense(o2, i2); end
                if actions.wpair then table.insert(o2, i2 .. '<equip set="DualWieldWeapons" />'); end
            end } }, equip_set('TP_Hybrid'));
        end;
    end
    -- RNG: engaged = ranged gear (Midshot, the gun version with the gun); /NIN or /DNC = the TP set (melee)
    if have.__shoot then
        local gun = gun_name_for(abbr);
        local function shoot(o, i)
            if have.Midshot_Gun and gun then
                emit_chain(o, i, { { cond = attr('eq_range', gun), body = equip_set('Midshot_Gun') } }, equip_set('Midshot'));
            else
                equip_set('Midshot')(o, i);
            end
        end
        local melee = tp_body;
        tp_body = melee and function(o, i)
            emit_chain(o, i, { { cond = attr('p_subjob', 'NIN|DNC'), body = melee } }, shoot);
        end or shoot;
    end
    local idle_branches = {};
    if have.PDT then table.insert(idle_branches, { cond = 'advanced="$Mode=pdt"', body = equip_set('PDT') }); end
    if have.MDT then table.insert(idle_branches, { cond = 'advanced="$Mode=mdt"', body = equip_set('MDT') }); end
    if have.Evasion then table.insert(idle_branches, { cond = 'advanced="$Mode=eva"', body = equip_set('Evasion') }); end
    if have.Refresh then table.insert(idle_branches, { cond = 'advanced="$Refresh=on"', body = equip_set('Refresh') }); end
    if have.Idle_NIN then table.insert(idle_branches, { cond = attr('p_subjob', 'NIN'), body = equip_set('Idle_NIN') }); end
    if have.Idle_Mage then table.insert(idle_branches, { cond = attr('p_subjob', 'WHM|BLM|RDM|SMN|SCH|GEO'), body = equip_set('Idle_Mage') }); end
    do                                                               -- SMN: the summoned avatar's own set (by its name)
        local by = {};
        for _, p in ipairs(actions.avatar_sets(have)) do by[p[2]] = by[p[2]] and (by[p[2]] .. '|' .. p[1]) or p[1]; end
        local ids = {};
        for id in pairs(by) do table.insert(ids, id); end
        table.sort(ids);
        for _, id in ipairs(ids) do table.insert(idle_branches, { cond = attr('pet_name', by[id]), body = equip_set(id) }); end
    end
    if have.Idle_Avatar then table.insert(idle_branches, { cond = attr('pet_active', 'true'), body = equip_set('Idle_Avatar') }); end
    -- PUP: automaton out -> its gear (tank, or ranged while /petranged is on)
    if have.PetTank or have.PetRanged then
        table.insert(idle_branches, { cond = attr('pet_active', 'true'), body = function(o, i)
            if have.PetTank and have.PetRanged then
                emit_chain(o, i, { { cond = 'advanced="$PetRanged=on"', body = equip_set('PetRanged') } }, equip_set('PetTank'));
            else
                equip_set(have.PetTank and 'PetTank' or 'PetRanged')(o, i);
            end
        end });
    end
    -- A set tied to a buff (Counterstance) is worn on top of your engaged gear for as long as the buff is up
    local function buff_overlays(o, i)
        for _, b in ipairs(built) do
            if b.desc.engaged_buff then
                emit_chain(o, i, { { cond = attr('buffactive', b.desc.engaged_buff), body = equip_set(b.desc.name) } }, nil);
            end
        end
    end
    local top = {};
    if tp_body then
        table.insert(top, { cond = attr('p_status', 'engaged'), body = function(o, i)
            emit_chain(o, i, engaged, tp_body);
            -- /th ON: the TH pieces on top of whatever engaged set / mode (like GearSwap / LuAshitacast)
            if have.TH then emit_chain(o, i, { { cond = 'advanced="$TH=on"', body = equip_set('TH') } }, nil); end
            buff_overlays(o, i);
        end });
    end
    if have.Resting then table.insert(top, { cond = attr('p_status', 'resting'), body = equip_set('Resting') }); end
    emit_chain(out, '        ', top, have.Idle and function(o, i)
        emit_chain(o, i, idle_branches, have.Idle_Night and function(o2, i2)   -- (gear that changes with the time of day: the night version 18:00-05:59)
            emit_chain(o2, i2, { { cond = attr('e_time', '>17.59|<6.00'), body = equip_set('Idle_Night') } }, equip_set('Idle'));
        end or equip_set('Idle'));
        if have.Sublimation then
            emit_chain(o, i, { { cond = attr('buffactive', 'Sublimation: Activated'), body = equip_set('Sublimation') } }, nil);
        end
        for _, b in ipairs(built) do                     -- buff sets that apply engaged or not (THF Trick Attack)
            if b.desc.engaged_buff and b.desc.buff_any then
                emit_chain(o, i, { { cond = attr('buffactive', b.desc.engaged_buff), body = equip_set(b.desc.name) } }, nil);
            end
        end
        if have.Movement then
            table.insert(o, i .. '<!-- Running: movement speed gear -->');
            emit_chain(o, i, { { cond = attr('p_ismoving', 'true'), body = equip_set('Movement') } }, nil);
            if have.DesertBoots then
                table.insert(o, i .. '<!-- Running in earth weather: Desert Boots -->');
                emit_chain(o, i, { { cond = attr('p_ismoving', 'true'), body = function(o2, i2)
                    emit_chain(o2, i2, { { cond = attr('e_weather', 'Earth*'), body = equip_set('DesertBoots') } }, nil);
                end } }, nil);
            end
        end
    end or nil);
    if have.Regain then
        add('        <!-- /regain ON: your Regain set on top of whatever set is active (idle or engaged) -->');
        emit_chain(out, '        ', { { cond = 'advanced="$Regain=on"', body = equip_set('Regain') } }, nil);
    end
    if have.Learn then
        add('        <!-- /learn ON: your AF hands on top of whatever set is active, to learn blue magic -->');
        emit_chain(out, '        ', { { cond = 'advanced="$Learn=on"', body = equip_set('Learn') } }, nil);
    end
    if have.DW or actions.wlk then
        add('        <!-- /dw ON (or a weapon set like /greataxe): those weapons on top of whatever set is active -->');
        local dwb = {};
        for _, w in ipairs(actions.wlk or {}) do table.insert(dwb, { cond = 'advanced="$WSet=' .. w[1] .. '"', body = equip_set(w[1]) }); end
        if have.DW then table.insert(dwb, { cond = 'advanced="$DW=on"', body = equip_set('DW') }); end
        if have.DW and have.__lockcmd == 'dw' then table.insert(dwb, { cond = 'advanced="$DW=auto" p_subjob="NIN|DNC"', body = equip_set('DW') }); end
        emit_chain(out, '        ', dwb, nil);
    end
    if have.Leveling then
        add('        <!-- Level 30 and below (natural or level sync): your leveling gear on top (/leveling turns it off) -->');
        emit_chain(out, '        ', { { cond = 'p_joblevel="<31" advanced="$Leveling=on"', body = equip_set('Leveling') } }, nil);
    end
    if actions.wpair then
        add('        <!-- /NIN or /DNC: your weapon pair stays on (no TP lost to weapon swaps) -->');
        emit_chain(out, '        ', { { cond = attr('p_subjob', 'NIN|DNC'), body = equip_set('DualWieldWeapons') } }, nil);
    end
    add('    </idlegear>');
    add('');

    -- Precast
    if have.Precast or have.Precast_Cure or have.Precast_Song then
        add('    <premagic>');
        local b = {};
        if have.Precast_Cure then table.insert(b, { cond = attr('ad_name', R.cure), body = equip_set('Precast_Cure') }); end
        if have.Precast_Song then table.insert(b, { cond = attr('ad_type', 'bardsong'), body = equip_set('Precast_Song') }); end
        emit_chain(out, '        ', b, have.Precast and equip_set('Precast') or nil);
        if have.Breath and R.breath_spells then
            add('        <!-- Spells that make the wyvern breathe: breath trigger piece on top -->');
            emit_chain(out, '        ', { { cond = attr('ad_name', R.breath_spells), body = equip_set('Breath') } }, nil);
        end
        add('    </premagic>');
        add('');
    end

    -- Midcast
    local m = {};
    local function pick(a, b2) return have[a] and a or (have[b2] and b2 or nil); end
    local xlc = actions.late_cure_fc(abbr, built, have);
    if have.Cure and xlc then
        -- PLD: the safe set (SIR) stays on; YunaGearOpt puts the Cure set on ~1 second before the cast lands
        table.insert(m, { cond = attr('ad_name', R.cure), body = function(o, i)
            table.insert(o, i .. '<!-- Late Cure: keep YunaGearOpt loaded; it puts the Cure set on shortly before the cast lands'
                .. ' (the number = the cast time; change how early with /ygo curelead <seconds>) -->');
            -- ' w' = the Cure set has weapons (written as Cure_Weapons): YunaGearOpt puts those on too
            local wflag = (actions.wsplit and actions.wsplit['Cure']) and ' w' or '';
            for _, cn in ipairs(actions.CURES) do
                local cast = actions.cure_cast_time(cn) * (100 - xlc) / 100;
                table.insert(o, i .. string.format('<if ad_name="%s"><command>/ygo latecure %.2f%s</command></if>', cn, cast, wflag));
            end
        end });
    elseif have.Cure then table.insert(m, { cond = attr('ad_name', R.cure), body = with_obi('Cure', obis, 'light') }); end
    if have.Stoneskin then table.insert(m, { cond = attr('ad_name', 'Stoneskin'), body = equip_set('Stoneskin') }); end
    if have.Healing then table.insert(m, { cond = attr('ad_skill', 'healingmagic'), body = equip_set('Healing') }); end
    if have.Enhancing then table.insert(m, { cond = attr('ad_skill', 'enhancingmagic'), body = equip_set('Enhancing') }); end
    if have.Enfeebling_MND or have.Enfeebling_INT then
        local mnd, int = pick('Enfeebling_MND', 'Enfeebling_INT'), pick('Enfeebling_INT', 'Enfeebling_MND');
        table.insert(m, { cond = attr('ad_skill', 'enfeeblingmagic'), body = function(o, i)
            emit_chain(o, i, { { cond = attr('ad_name', R.enfeebling_mnd), body = equip_set(mnd) } }, equip_set(int));
        end });
    end
    if have.Divine then table.insert(m, { cond = attr('ad_skill', 'divinemagic'), body = with_obi('Divine', obis, 'light') }); end
    if have.Nuke or have.Nuke_MB or have.MagicAcc then
        local nuke = pick('Nuke', 'Nuke_MB') or 'MagicAcc';
        table.insert(m, { cond = attr('ad_skill', 'elementalmagic'), body = function(o, i)
            local b = {};
            if have.MagicAcc then table.insert(b, { cond = attr('ad_name', R.elemental_dot), body = equip_set('MagicAcc') }); end
            if have.Nuke_MB then table.insert(b, { cond = 'advanced="$MB=on"', body = with_obi('Nuke_MB', obis) }); end
            emit_chain(o, i, b, with_obi(nuke, obis));
        end });
    end
    if have.Dark or have.DrainAspir then
        table.insert(m, { cond = attr('ad_skill', 'darkmagic'), body = function(o, i)
            local b = {};
            if have.DrainAspir then table.insert(b, { cond = attr('ad_name', R.drain_aspir), body = with_obi('DrainAspir', obis, 'dark') }); end
            emit_chain(o, i, b, have.Dark and equip_set('Dark') or nil);
        end });
    end
    if have.Ninjutsu then table.insert(m, { cond = attr('ad_skill', 'ninjutsu'), body = with_obi('Ninjutsu', obis) }); end
    if have.Songs_Buff or have.Songs_Debuff then
        local buff, debuff = pick('Songs_Buff', 'Songs_Debuff'), pick('Songs_Debuff', 'Songs_Buff');
        table.insert(m, { cond = attr('ad_skill', 'singing'), body = function(o, i)
            emit_chain(o, i, { { cond = attr('ad_name', R.song_debuff), body = equip_set(debuff) } }, equip_set(buff));
            sblock(o, i);                                    -- BRD: the song type's own instrument
        end });
    end
    if have.Precast and (data.utsusemi_precast or {})[abbr] then
        table.insert(m, { cond = attr('ad_name', 'Utsusemi*'), body = equip_set('Precast') });
    end
    if have.BlueMagic then table.insert(m, { cond = attr('ad_skill', 'bluemagic'), body = equip_set('BlueMagic') }); end
    if have.Geomancy then table.insert(m, { cond = attr('ad_skill', 'geomancy'), body = equip_set('Geomancy') }); end
    -- Spells with their own set (Flash, Reprisal, Phalanx) come before the magic-skill rules
    for i, p in ipairs(spell_set_list(have, abbr)) do
        local wobi = (data.sets[p[2]] or {}).obi;              -- BLU magical spells: + the weather / day obi
        local body = wobi and with_obi(p[2], obis) or equip_set(p[2]);
        if (data.keep_range_songs or {})[abbr] then                -- BRD Ballad, Lullaby / Finale: + the song's instrument
            local b0 = body;
            body = function(o2, i2) b0(o2, i2); sblock(o2, i2); end;
        end
        table.insert(m, i, { cond = attr('ad_name', p[1]), body = body });
    end
    local base_mid = job_base(data.midcast_base, abbr, have);
    do
        add('    <midmagic>');
        -- Utsusemi: Ichi can't replace Ni's shadows: cancel them first (YunaGearOpt sends the cancel; keep it loaded)
        add('        <if ad_name="Utsusemi: Ichi"><command>/ygo cancelshadows</command></if>');
        if base_mid then
            add('        <!-- Every spell: ' .. base_mid .. ' first, then the spell\'s own set on top -->');
            add(string.format('        <equip set="%s" />', base_mid));
        end
        emit_chain(out, '        ', m, nil);
        add('    </midmagic>');
        add('');
    end

    -- Weaponskills
    local ws_b, has_default = {}, have.WS ~= nil;
    for _, b in ipairs(built) do
        if b.desc.kind == 'ws' and b.desc.id ~= 'WS' then
            local cond = b.desc.ws.id and attr('ad_id', b.desc.ws.id) or attr('ad_name', b.desc.ws.name);
            table.insert(ws_b, { cond = cond, body = equip_set(b.desc.name) });
            ws_b[#ws_b].comment = b.desc.ws.name;
        end
    end
    for _, m in ipairs(actions.ws_moved(abbr, have)) do           -- PLD: Atonement in the Enmity set
        table.insert(ws_b, { cond = attr('ad_id', m.id), body = equip_set(m.set) });
        ws_b[#ws_b].comment = m.name;
    end
    if #ws_b > 0 or has_default then
        add('    <weaponskill>');
        emit_chain(out, '        ', ws_b, has_default and equip_set('WS') or nil);
        if have.MightyStrikes then
            local ms = have.MightyStrikes;
            local ids = ws_ids_for(ms.ws_only);
            local strs = {};
            for _, id in ipairs(ids) do table.insert(strs, tostring(id)); end
            add('        <!-- Mighty Strikes active: ' .. xml_escape(table.concat(ms.ws_only or {}, ', ')) .. ' -->');
            emit_chain(out, '        ', { { cond = attr('buffactive', 'Mighty Strikes'), body = function(o, i)
                if #strs > 0 then
                    emit_chain(o, i, { { cond = attr('ad_id', table.concat(strs, '|')), body = equip_set('MightyStrikes') } }, nil);
                else
                    equip_set('MightyStrikes')(o, i);
                end
            end } }, nil);
        end
        add('    </weaponskill>');
        add('');
    end

    -- Ranged
    local gun = gun_name_for(abbr);
    local function ranged_block(tag, base)
        if not have[base] then return; end
        add('    <' .. tag .. '>');
        if have[base .. '_Gun'] and gun then
            emit_chain(out, '        ', { { cond = attr('eq_range', gun), body = equip_set(base .. '_Gun') } }, equip_set(base));
        else
            equip_set(base)(out, '        ');
        end
        if have.Barrage then                             -- RNG: Barrage up -> the AF hands on the shot
            emit_chain(out, '        ', { { cond = attr('buffactive', 'Barrage'), body = equip_set('Barrage') } }, nil);
        end
        if have.UnlimitedShot then                       -- RNG: Unlimited Shot up -> your rare ammo on the shot
            emit_chain(out, '        ', { { cond = attr('buffactive', 'Unlimited Shot'), body = equip_set('UnlimitedShot') } }, nil);
        end
        add('    </' .. tag .. '>');
        add('');
    end
    ranged_block('preranged', 'Preshot');
    ranged_block('midranged', 'Midshot');

    -- Job abilities
    local ja = {};
    if have.Waltz then table.insert(ja, { cond = attr('ad_type', 'waltz'), body = equip_set('Waltz') }); end
    if have.QuickDraw then table.insert(ja, { cond = attr('ad_type', 'quickdraw'), body = equip_set('QuickDraw') }); end
    if have.BP_Delay then table.insert(ja, { cond = attr('ad_type', 'bloodpactrage|bloodpactward'), body = equip_set('BP_Delay') }); end
    for _, p in ipairs(ja_list(built)) do
        table.insert(ja, { cond = attr('ad_name', p[1]), body = equip_set(p[2]) });
    end
    for _, b in ipairs(built) do
        if b.desc.sp_ability then
            table.insert(ja, { cond = attr('ad_name', b.desc.sp_ability), body = equip_set(b.desc.name) });
        end
    end
    if have.PhantomRoll then
        table.insert(ja, { cond = attr('ad_type', 'corsairroll'), body = equip_set('PhantomRoll') });
        table.insert(ja, { cond = attr('ad_name', 'Double-Up'), body = equip_set('PhantomRoll') });
    end
    local base_ja = job_base(data.ability_base, abbr, have);
    if #ja > 0 or base_ja or #jugs > 0 then
        add('    <jobability>');
        if base_ja then
            add('        <!-- Every ability: ' .. base_ja .. ' first, then the ability\'s own pieces on top -->');
            add(string.format('        <equip set="%s" />', base_ja));
        end
        emit_chain(out, '        ', ja, nil);
        -- BST: the jug you chose (/jug for Call Beast, /loyaljug for Bestial Loyalty) goes in the ammo slot
        if #jugs > 0 then
            for _, jv in ipairs({ { 'Call Beast', 'Jug' }, { 'Bestial Loyalty', 'Loyal' } }) do
                add(string.format('        <if %s>', attr('ad_name', jv[1])));
                for i, n in ipairs(jugs) do
                    if jv[2] ~= 'Jug' or not actions.jug_skip(n) then
                        add(string.format('            <if %s><equip><ammo>%s</ammo></equip></if>', attr('advanced', '$' .. jv[2] .. '=' .. i), xml_escape(n)));
                    end
                end
                add('        </if>');
            end
        end
        add('    </jobability>');
        add('');
    end

    local pet_b = {};
    if have.BloodPact then table.insert(pet_b, { cond = attr('ad_type', 'bloodpactrage|bloodpactward'), body = equip_set('BloodPact') }); end
    if have.BreathPotency and R.pet_breath then table.insert(pet_b, { cond = attr('ad_name', R.pet_breath), body = equip_set('BreathPotency') }); end
    if have.Ready_Magic and R.pet_magic then table.insert(pet_b, { cond = attr('ad_name', R.pet_magic), body = equip_set('Ready_Magic') }); end
    if #pet_b > 0 or have.Ready then
        add('    <petskill>');
        -- BST: any other pet move (Ready / Sic) wears the Ready set
        emit_chain(out, '        ', pet_b, have.Ready and equip_set('Ready') or nil);
        add('    </petskill>');
    end

    add('</ashitacast>');

    -- Pieces stored in bags LegacyAC can't equip from
    local stored = {};
    for _, b in ipairs(built) do
        for _, c in pairs(b.assign) do
            if not EQUIP_BAGS[c.item.where] then stored[c.item.name .. ' (' .. c.item.where .. ')'] = true; end
        end
    end
    for _, o in pairs(obis) do if not EQUIP_BAGS[o.where] then stored[o.name .. ' (' .. o.where .. ')'] = true; end end

    actions.wsplit, actions.wpair, actions.wdw, actions.wdw_auto, actions.wlk = nil, nil, nil, nil, nil;
    return table.concat(out, '\n') .. '\n', #built, stored;
end

local function write_file(path, text)
    local f, err = io.open(path, 'w');
    if f == nil then return false, err; end
    f:write(text);
    f:close();
    return true;
end

-- Make sure an export folder exists (shipped in the zip, but recreated if someone deleted it)
local function ensure_dir(dir)
    local probe = dir .. '.ygo_probe';
    local f = io.open(probe, 'w');
    if f then f:close(); os.remove(probe); return true; end
    for _, fn in ipairs({ 'create_directory', 'create_dir' }) do
        if ashita.fs and ashita.fs[fn] then
            local ok = pcall(ashita.fs[fn], dir);
            if ok then return true; end
        end
    end
    pcall(os.execute, 'mkdir "' .. dir:gsub('[\\/]+$', '') .. '"');
    return true;
end

-- Your own code in an exported LuAshitacast / GearSwap file: everything between these two lines is kept when you export again
actions.OWN_START = '-- ===== YOUR OWN CODE: start. YunaGearOpt keeps everything from here to the end line when you export again =====';
actions.OWN_END = '-- ===== YOUR OWN CODE: end =====';
function actions.own_block()
    return table.concat({ actions.OWN_START,
        '-- Put your own aliases, toggles and commands here. This runs after the code above, so it can also change',
        '-- any function above (keep the old one first, e.g. local ygo_cmd = <the function>, and call it for the rest).',
        '', actions.OWN_END, '' }, string.char(10));
end
function actions.keep_own(old, new)                                  -- the new text, with the old file's own-code section in it
    local function span(t)
        local a = t:find(actions.OWN_START, 1, true);
        if not a then return nil; end
        local b = t:find(actions.OWN_END, a, true);
        if not b then return nil; end
        return a, b + #actions.OWN_END - 1;
    end
    local oa, ob = span(old);
    local na, nb = span(new);
    if not oa or not na then return new, false; end
    return new:sub(1, na - 1) .. old:sub(oa, ob) .. new:sub(nb + 1), true;
end

-- Overwrite an export. If the file there wasn't made by YunaGearOpt (your hand-made XML/Lua), it's backed up
-- once first as NAME_backup_<date>.ext. Files YunaGearOpt made are overwritten, but their "your own code" section is
-- kept (and a file made before that section existed is backed up once, in case you had changed it by hand).
local function write_export(dir, fname, text)
    local path = dir .. fname;
    local backup = nil;
    local f = io.open(path, 'r');
    if f then
        local old = f:read('*a');
        f:close();
        local ygo = old:find('Generated by YunaGearOpt', 1, true) ~= nil;
        local before_own = ygo and text:find(actions.OWN_START, 1, true) and not old:find(actions.OWN_START, 1, true);
        if ygo then text = actions.keep_own(old, text); end
        if not ygo or before_own then
            local base, ext = fname:match('^(.*)(%.[^%.]+)$');
            backup = (base or fname) .. '_backup_' .. os.date('%Y%m%d_%H%M%S') .. (ext or '');
            if not write_file(dir .. backup, old) then backup = nil; end
        end
    end
    return write_file(path, text), backup;
end

-- Export folders inside the addon: legacyac\ for XML, gearswap\ for Lua
local function export_dir(kind)
    local dir = base_path() .. kind .. '\\';
    ensure_dir(dir);
    return dir;
end

local function export_full()
    local abbr = JOBS[ui.job];
    local xml, count, stored = build_full_xml(ui.job);
    local fname = string.format('%s_%s.xml', player_name(), abbr);
    imgui.SetClipboardText(xml);

    local saved, backups = {}, {};
    local okA = write_export(export_dir('legacyac'), fname, xml);
    if okA then table.insert(saved, 'addons\\yunagearopt\\legacyac\\' .. fname); end
    local install = '';
    pcall(function() install = AshitaCore:GetInstallPath(); end);
    local failed = nil;
    if install ~= '' then
        -- LegacyAC reads only from config\LegacyAC: create it first (it doesn't exist if LegacyAC was never used)
        local dir = install:gsub('[\\/]+$', '') .. '\\config\\LegacyAC\\';
        ensure_dir(dir);
        local ok, bak = write_export(dir, fname, xml);
        if ok then table.insert(saved, 'config\\LegacyAC\\' .. fname); else failed = dir; end
        if bak then table.insert(backups, 'config\\LegacyAC\\' .. bak); end
    end

    msg(string.format('%s XML exported: %d sets (also copied to clipboard).', abbr, count));
    for _, p in ipairs(saved) do msg('  Saved: ' .. p); end
    if failed then
        msg('  Could not save into ' .. failed .. ' - LegacyAC reads only from there.');
        msg('  Copy ' .. fname .. ' from addons\\yunagearopt\\legacyac\\ into that folder, then type /la load');
    end
    for _, b in ipairs(backups) do msg('  Your previous ' .. fname .. ' was kept as: ' .. b); end
    local list = {};
    for k in pairs(stored) do table.insert(list, k); end
    if #list > 0 then
        table.sort(list);
        msg('  Move these to Inventory/Wardrobe so LegacyAC can equip them: ' .. table.concat(list, ', '));
    end
end


----------------------------------------------------------------------------------------------------
-- GearSwap export (Windower: addons/GearSwap/data/CharacterName_JOB.lua)
----------------------------------------------------------------------------------------------------
local GS_SLOT = { main = 'main', sub = 'sub', range = 'range', ammo = 'ammo', head = 'head', neck = 'neck',
    ear1 = 'left_ear', ear2 = 'right_ear', body = 'body', hands = 'hands', ring1 = 'left_ring', ring2 = 'right_ring',
    back = 'back', waist = 'waist', legs = 'legs', feet = 'feet' };
local GS_ELEMENT = { fire = 'Fire', ice = 'Ice', wind = 'Wind', earth = 'Earth', thunder = 'Lightning',
    water = 'Water', light = 'Light', dark = 'Dark' };

-- "Cure*|Cura*" -> { "^Cure", "^Cura" }  (LegacyAC wildcards to Lua patterns)
local function wild_to_patterns(rule)
    local list = {};
    for part in (rule or ''):gmatch('[^|]+') do
        local starts, ends = part:sub(1, 1) ~= '*', part:sub(-1) ~= '*';
        local core = part:gsub('^%*', ''):gsub('%*$', '');
        core = core:gsub('([%^%$%(%)%%%.%[%]%+%-%?])', '%%%1'):gsub('%*', '.*');
        table.insert(list, (starts and '^' or '') .. core .. (ends and '$' or ''));
    end
    return list;
end

local function lua_list(list)
    local parts = {};
    for _, v in ipairs(list) do table.insert(parts, string.format('%q', v)); end
    return '{ ' .. table.concat(parts, ', ') .. ' }';
end

local function gs_name(name)
    local map = data.gs_names or {};
    for k, v in pairs(map) do if k:lower() == name:lower() then return v; end end
    return name;
end

local function build_gearswap(job_id)
    local abbr = JOBS[job_id];
    local built, have = {}, {};
    for _, desc in ipairs(actions.export_sets(job_id)) do
        local assign = actions.opt_full(job_id, desc, ui.pins[abbr .. '|' .. desc.id] or {});
        if next(assign) ~= nil and not actions.tod_same(desc, assign, built) then
            table.insert(built, { desc = desc, assign = assign, lv = actions.level_variants(job_id, desc, ui.pins[abbr .. '|' .. desc.id] or {}, assign) });
            have[desc.name] = true;
        end
    end
    actions.pair_sides(built);                                       -- (rings / earrings on one side in every set)
    local R, obis = data.rules or {}, owned_obis();
    local jugs = (abbr == 'BST') and actions.owned_jugs(job_id) or {};
    have.__jugs = #jugs > 0;
    have.__shoot = (actions.SHOOT_ENGAGED[abbr] and have.Midshot) and true or nil;   -- RNG: Midshot when engaged
    have.__lockcmd = ((data.tp_lock_jobs or {})[abbr]) and 'tp' or 'dw';            -- the weapon lock's command
    have.__nohybrid = (data.engaged_dw or {})[abbr] == true;   -- PLD: no /hybrid (TP - Engaged is automatic)
    local o = {};
    local function add(line) table.insert(o, line); end

    add(string.format('-- Generated by YunaGearOpt %s for %s (%s) on %s from the gear you own.', addon.version, player_name(), abbr, os.date('%Y-%m-%d %H:%M')));
    add('-- Put this file in Windower/addons/GearSwap/data/ as ' .. player_name() .. '_' .. abbr .. '.lua');
    add('-- Commands (type them like normal commands): ' .. table.concat((function() local _, c = actions.slash_cmds(have); local o = {}; for _, x in ipairs(c) do table.insert(o, '/' .. x); end; return o; end)(), ' ') .. ' /warp');
    add('--   (or //gs c pdt, //gs c idle ... the same toggles)');
    if abbr == 'PUP' then add('-- PUP: while the automaton is out you wear its gear; //gs c petranged switches tank / ranged gear'); end
    add('');
    add('function get_sets()');
    do                                                       -- the job's macro book / page (YunaGearOpt setting)
        local mm = (s.macros or {})[abbr] or {};
        local mb, mp = tonumber(mm.book) or 0, tonumber(mm.page) or 0;
        if mb > 0 then
            add(string.format("    send_command('input /macro book %d%s')", mb, mp > 0 and string.format('; wait 0.5; input /macro set %d', mp) or ''));
        end
    end
    add('    sets = {}');
    add('');
    for _, b in ipairs(built) do
        add(string.format('    -- %s', b.desc.label));
        local parts, covered = {}, covered_slots(b.assign);
        for _, def in ipairs(SLOTS) do
            local c = b.assign[def.key];
            if covered[def.key] then
                table.insert(parts, string.format('        %s = empty,', GS_SLOT[def.key]));
            elseif c then
                table.insert(parts, string.format('        %s = %q,', GS_SLOT[def.key], gs_name(c.item.name)));
            end
        end
        add(string.format('    sets[%q] = {', b.desc.name));
        for _, p in ipairs(parts) do add(p); end
        add('    }');
    end
    add('');
    add('    -- LEVEL SYNC: below the level a set needs, your best gear for your level goes on top (slots that change only)');
    add('    level_sets = {');
    for _, b in ipairs(built) do
        if b.lv then
            add(string.format('        [%q] = { need = %d,', b.desc.name, b.lv.need));
            for _, e in ipairs(b.lv.list) do
                local parts, covered = {}, covered_slots(e.assign);
                for _, def in ipairs(SLOTS) do
                    local c = e.assign[def.key];
                    if covered[def.key] then table.insert(parts, string.format('%s = empty', GS_SLOT[def.key]));
                    elseif c then table.insert(parts, string.format('%s = %q', GS_SLOT[def.key], gs_name(c.item.name))); end
                end
                add(string.format('            { %d, { %s } },', e.need, table.concat(parts, ', ')));
            end
            add('        },');
        end
    end
    add('    }');
    add('');
    add('    -- Weaponskill id -> set name (ids are the same in every client language)');
    add('    ws_map = {');
    for _, b in ipairs(built) do
        if b.desc.kind == 'ws' and b.desc.ws and b.desc.ws.id then
            add(string.format('        [%d] = %q, -- %s', b.desc.ws.id, b.desc.name, b.desc.ws.name));
        end
    end
    for _, m in ipairs(actions.ws_moved(abbr, have)) do
        add(string.format('        [%d] = %q, -- %s', m.id, m.set, m.name));
    end
    add('    }');
    add('');
    add('    -- RNG: the gun tells Preshot / Midshot apart from the bow versions');
    add('    gun_range = ' .. (gun_name_for(abbr) and string.format('%q', gun_name_for(abbr)) or 'nil'));
    add('    shoot_engaged = ' .. tostring(have.__shoot == true) .. '   -- RNG: ranged gear when engaged (TP set with /NIN or /DNC)');
    add('    mage_sub = { WHM = true, BLM = true, RDM = true, SMN = true, SCH = true, GEO = true }   -- Idle_Mage with these subjobs');
    add('');
    add('    -- Sets worn on top of TP while a buff is active (e.g. Counterstance)');
    add('    engaged_buffs = {');
    for _, b in ipairs(built) do
        if b.desc.engaged_buff then add(string.format('        { buff = %q, set = %q, always = %s },', b.desc.engaged_buff, b.desc.name, tostring(b.desc.buff_any == true))); end
    end
    add('    }');
    add('');
    add('    -- Job abilities that wear their own set');
    add('    ja_map = {');
    for _, p in ipairs(ja_list(built)) do add(string.format('        [%q] = %q,', p[1], p[2])); end
    add('    }');
    add('');
    add('    -- 2-hour (SP ability) -> Summit set');
    add('    sp_map = {');
    for _, b in ipairs(built) do
        if b.desc.sp_ability then add(string.format('        [%q] = %q,', b.desc.sp_ability, b.desc.name)); end
    end
    add('    }');
    add('');
    add('    -- Elemental obis you own (worn when weather, day or a storm buff matches the spell element)');
    add('    obis = {');
    local els = {};
    for e in pairs(obis) do table.insert(els, e); end
    table.sort(els);
    for _, e in ipairs(els) do
        add(string.format('        [%q] = { obi = %q, storm = %q },', GS_ELEMENT[e], gs_name(obis[e].name), obis[e].storm));
    end
    add('    }');
    add('');
    add('    rules = {');
    add('        cure        = ' .. lua_list(wild_to_patterns(R.cure)) .. ',');
    add('        enf_mnd     = ' .. lua_list(wild_to_patterns(R.enfeebling_mnd)) .. ',');
    add('        ele_dot     = ' .. lua_list(wild_to_patterns(R.elemental_dot)) .. ',');
    add('        drain_aspir = ' .. lua_list(wild_to_patterns(R.drain_aspir)) .. ',');
    add('        song_debuff = ' .. lua_list(wild_to_patterns(R.song_debuff)) .. ',');
    add('        breath = ' .. lua_list(wild_to_patterns(R.breath_spells)) .. ',');
    add('        pet_breath = ' .. lua_list(wild_to_patterns(R.pet_breath)) .. ',');
    add('        pet_magic = ' .. lua_list(wild_to_patterns(R.pet_magic or '')) .. ',');
    add('    }');
    add('    utsusemi_precast = ' .. tostring((data.utsusemi_precast or {})[abbr] == true));
    add('');
    add('    -- Spells with their own midcast set, and the base set worn first for every spell / ability (tanks)');
    add('    spell_sets = {');
    for _, p in ipairs(spell_set_list(have, abbr)) do
        add(string.format('        { pats = %s, set = %q%s },', lua_list(wild_to_patterns(p[1])), p[2],
            (data.sets[p[2]] or {}).obi and ', obi = true' or ''));
    end
    add('    }');
    add('    -- SMN: the summoned avatar\'s own idle set');
    add('    avatar_sets = {');
    for _, p in ipairs(actions.avatar_sets(have)) do add(string.format('        [%q] = %q,', p[1], p[2])); end
    add('    }');
    add('    -- BRD: song types whose own instrument gives a bigger bonus (worn on top of the song set)');
    add('    song_inst = {');
    for _, si in ipairs(actions.song_instruments(job_id, built, have)) do
        add(string.format('        { pats = %s, item = %q },', lua_list(wild_to_patterns(si.pat)), gs_name(si.name)));
    end
    add('    }');
    local bm, ba = job_base(data.midcast_base, abbr, have), job_base(data.ability_base, abbr, have);
    add('    midcast_base = ' .. (bm and string.format('%q', bm) or 'nil'));
    local lc = actions.late_cure_fc(abbr, built, have);
    add('    -- PLD: Cures stay in the safe set and swap to Cure potency about 1 second before the cast ends (fc = your Cure fast cast %)');
    add('    late_cure = ' .. (lc and string.format('{ fc = %d, lead = 1.5 }', lc) or 'nil') .. '   -- lead: seconds before the cast lands');
    add('    ability_base = ' .. (ba and string.format('%q', ba) or 'nil'));
    add('    -- With /NIN or /DNC: your dual-wield pair instead of a set\'s weapons (none picked = weapons left alone)');
    add('    weapon_auto = ' .. tostring(s.weapon_mode == 1 and actions.dw_pair(abbr) ~= nil));   -- only with a picked /NIN /DNC pair
    add('    -- PLD: engaged in TP_Hybrid (TP - Engaged); with /NIN or /DNC in TP (TP - Offense) with the weapon pair');
    add('    engaged_dw = ' .. tostring((data.engaged_dw or {})[abbr] == true and have.TP_Hybrid == true));
    local gpair = (s.weapon_mode == 1) and actions.dw_pair(abbr) or nil;
    add('    dw_pair = ' .. (gpair and string.format('{ main = %q, sub = %q }', gs_name(gpair.main or ''), gs_name(gpair.sub or '')) or 'nil')
        .. '   -- worn instead of a set\'s weapons with /NIN or /DNC');
    add('');
    local prc = data.phalanx_received;
    local function id_set(ids)
        local parts = {};
        for _, id in ipairs(ids or {}) do table.insert(parts, string.format('[%d] = true', id)); end
        return '{ ' .. table.concat(parts, ', ') .. ' }';
    end
    add('    -- Phalanx cast on you: wear this set for a few seconds (Phalanx II aimed at you / Phalanx from a party member)');
    add('    phalanx_set = ' .. ((prc and have[prc.set]) and string.format('%q', prc.set) or 'nil'));
    add('    phalanx_single, phalanx_party = ' .. id_set(prc and prc.single) .. ', ' .. id_set(prc and prc.party));
    add(string.format('    phalanx_single_time, phalanx_party_time, phalanx_until = %d, %d, 0',
        (prc and prc.single_time) or 5, (prc and prc.party_time) or 8));
    add('');
    local ms_line = {};
    for _, b in ipairs(built) do
        if b.desc.id == 'MightyStrikes' then
            for _, id in ipairs(ws_ids_for(b.desc.ws_only)) do table.insert(ms_line, string.format('[%d] = true', id)); end
        end
    end
    add('    -- Weaponskills that use the MightyStrikes set while Mighty Strikes is active');
    add('    ms_ws = { ' .. table.concat(ms_line, ', ') .. ' }');
    add('');
    add('    -- Toggles you can type as /pdt, /mdt, /hybrid, /idle... (they run //gs c <name>)');
    add('    slash_cmds = ' .. actions.slash_cmds(have));
    add("    Mode, MB, TH, Moving, RefreshOn, DWOn = 'normal', false, false, false, false, false");
    do
        local wc, wn, wo = actions.wlock_literals(have);
        add('    -- Weapon sets: //gs c greataxe (and the others) keeps that set\'s weapons on; again = free; //gs c weapons = the next one');
        add('    WLock, wset_cmd, wset_name, wset_order = nil, ' .. wc .. ', ' .. wn .. ', ' .. wo);
    end
    if have.DW and have.__lockcmd == 'dw' then add("    DWOn = (player.sub_job == 'NIN' or player.sub_job == 'DNC')   -- /NIN or /DNC: /dw on by itself"); end
    add("    RegainOn = false");
    add("    LearnOn = false       -- BLU: //gs c learn wears your AF hands on top, to learn blue magic");
    add("    PetRangedOn = false   -- PUP: //gs c petranged switches the automaton gear between tank and ranged");
    add("    LevelingOn = true     -- //gs c leveling: your Leveling set while you are level 30 or below");
    add('    -- BST: your jug pets; //gs c jug picks the one Call Beast puts on, //gs c loyaljug the one for Bestial Loyalty');
    add('    jugs, JugIdx, LoyalIdx = ' .. actions.jug_literal(jugs) .. ', ' .. actions.jug_idx('cb', jugs) .. ', ' .. actions.jug_idx('bl', jugs));
    add('    JugSkip = ' .. actions.jug_skip_literal() .. '   -- (Call Beast never uses these: Bestial Loyalty keeps the jug)');
    for _, b in ipairs(built) do
        if b.desc.lockstyle then
            add('');
            add('    -- Lockstyle: a few seconds after this file loads (login / job change), wear your look and lock it');
            add("    send_command('wait 3; gs equip sets.Lockstyle; wait 2; input /lockstyle on')");
        end
    end
    add('end');
    add('');
    add([[
local function matches(name, list)
    for _, p in ipairs(list or {}) do
        if name:match(p) then return true end
    end
    return false
end

-- KEEP THESE ITEMS: a slot wearing one of these (put on by your own macro, e.g. /equip ring1 "Warp Ring") is left
-- alone for keep_seconds so you can use it; then your sets take the slot back. Add your own (exact item names).
keep_items = {
    'Warp Ring', 'Echad Ring', 'Empress Band', 'Emperor Band', 'Anniversary Ring', 'Decennial Ring',
    'Dim. Ring (Holla)', 'Dim. Ring (Dem)', 'Dim. Ring (Mea)', 'Tavnazian Ring', 'Olduum Ring', 'Nexus Cape',
}
keep_seconds = 30
local keep_lower, keep_since = {}, {}
for _, n in ipairs(keep_items) do keep_lower[n:lower()] = true end
local function keep_filter(set)
    local worn = player.equipment or {}
    local now, copy = os.clock(), nil
    for slot in pairs(set) do
        local n = worn[slot]
        if type(n) == 'string' and keep_lower[n:lower()] then
            keep_since[slot] = keep_since[slot] or now
            if now - keep_since[slot] < keep_seconds then
                if copy == nil then copy = {} for k, v in pairs(set) do copy[k] = v end end
                copy[slot] = nil
            end
        else
            keep_since[slot] = nil
        end
    end
    return copy or set
end

local function eq(name)
    local set = sets[name]
    if not set then return false end
    set = keep_filter(set)
    -- /dw ON (or a weapon set like /greataxe): those weapons stay locked, no other set changes main / sub
    local lock = WLock or (DWOn and 'DW')
    if lock and name ~= lock then
        local copy = {}
        for k, v in pairs(set) do if k ~= 'main' and k ~= 'sub' then copy[k] = v end end
        equip(copy)
        return true
    end
    -- With /NIN or /DNC (dual wield): your dual-wield pair instead of the set's weapons, or your weapons stay
    if weapon_auto and name ~= 'DW' and (player.sub_job == 'NIN' or player.sub_job == 'DNC') then
        local copy, had = {}, false
        for k, v in pairs(set) do
            if k ~= 'main' and k ~= 'sub' then copy[k] = v else had = true end
        end
        if had and dw_pair then
            if dw_pair.main ~= '' then copy.main = dw_pair.main end
            if dw_pair.sub ~= '' then copy.sub = dw_pair.sub end
        end
        set = copy
    end
    equip(set)
    return true
end

-- LEVEL SYNC: below the level a set needs (level sync, leveling, prestige), your best gear for your level goes on top
do
    local eq_full = eq
    eq = function(name)
        local r = eq_full(name)
        local v = r and level_sets and level_sets[name]
        local lv = player.main_job_level or 99
        if v and lv > 0 and lv < v.need and #v > 0 then
            local pick = v[#v]
            for _, e in ipairs(v) do if lv >= e[1] then pick = e break end end
            equip(keep_filter(pick[2]))
        end
        return r
    end
end

-- Level 30 and below (natural or level sync): your Leveling set goes on top of EVERY set (actions too)
do
    local eq_set = eq
    eq = function(name)
        local r = eq_set(name)
        if r and name ~= 'Leveling' and LevelingOn and sets.Leveling and (player.main_job_level or 99) <= 30 then
            eq_set('Leveling')
        end
        return r
    end
end

local function obi(element)
    local o = obis[element]
    if o and (world.weather_element == element or world.day_element == element or buffactive[o.storm]) then
        equip({ waist = o.obi })
    end
end

-- BRD: the song type's own instrument (Minuet: Cornette ...) on top of the song set
local function song_instrument(name)
    for _, si in ipairs(song_inst or {}) do
        if matches(name, si.pats) then equip({ range = si.item }) return end
    end
end

-- Gun or bow? (RNG) The Preshot / Midshot set follows the ranged weapon you have equipped
local function ranged_set(base)
    local r = player.equipment and player.equipment.range
    if gun_range and r == gun_range and sets[base .. '_Gun'] then return base .. '_Gun' end
    return base
end

function idle_gear()
    if player.status == 'Engaged' then
        if Mode == 'pdt' and eq('PDT') then
        elseif Mode == 'mdt' and eq('MDT') then
        elseif Mode == 'hybrid' and eq('TP_Hybrid') then
        elseif Mode == 'acc' and eq('TP_Acc') then
        elseif Mode == 'petonly' and eq('TP_Pet') then
        elseif Mode == 'eva' and eq('Evasion') then
        elseif shoot_engaged and player.sub_job ~= 'NIN' and player.sub_job ~= 'DNC' and eq(ranged_set('Midshot')) then
        elseif engaged_dw and player.sub_job ~= 'NIN' and player.sub_job ~= 'DNC' and eq('TP_Hybrid') then
        elseif not eq('TP') then eq('Idle')
        end
        if TH then eq('TH') end
        for _, eb in ipairs(engaged_buffs) do
            if buffactive[eb.buff] then eq(eb.set) end
        end
    elseif player.status == 'Resting' and sets['Resting'] then
        eq('Resting')
    else
        if Mode == 'pdt' and eq('PDT') then
        elseif Mode == 'mdt' and eq('MDT') then
        elseif Mode == 'eva' and eq('Evasion') then
        elseif RefreshOn and eq('Refresh') then
        elseif player.sub_job == 'NIN' and eq('Idle_NIN') then
        elseif mage_sub[player.sub_job] and eq('Idle_Mage') then
        elseif pet.isvalid and ((avatar_sets[pet.name] and eq(avatar_sets[pet.name])) or eq('Idle_Avatar')) then
        elseif pet.isvalid and PetRangedOn and eq('PetRanged') then
        elseif pet.isvalid and eq('PetTank') then
        elseif (world.time >= 1080 or world.time < 360) and eq('Idle_Night') then   -- (night, 18:00-05:59: the night version of your idle gear)
        else eq('Idle')
        end
        if buffactive['Sublimation: Activated'] then eq('Sublimation') end
        for _, eb in ipairs(engaged_buffs) do
            if eb.always and buffactive[eb.buff] then eq(eb.set) end
        end
        if Moving then eq('Movement') end
        if Moving and world.weather_element == 'Earth' then eq('DesertBoots') end
    end
    if RegainOn then eq('Regain') end                 -- /regain: the Regain set on top (idle or engaged)
    if LearnOn then eq('Learn') end                   -- /learn: BLU's AF hands on top (to learn blue magic)
    if WLock then eq(WLock) elseif DWOn then eq('DW') end
    -- Level 30 and below (natural or level sync): your leveling gear on top
    if LevelingOn and sets.Leveling and (player.main_job_level or 99) <= 30 then eq('Leveling') end
    -- /NIN or /DNC: your weapon pair stays on (no TP lost to weapon swaps)
    if dw_pair and (player.sub_job == 'NIN' or player.sub_job == 'DNC') then equip(dw_pair) end
    if phalanx_set and os.clock() < phalanx_until then eq(phalanx_set) end
end

-- Phalanx received (logic from phalanx.lua): when a Phalanx starts on you, wear phalanx_set for a few seconds
local function in_party(id)
    local p = windower.ffxi.get_party()
    for _, k in ipairs({ 'p0', 'p1', 'p2', 'p3', 'p4', 'p5' }) do
        if p and p[k] and p[k].mob and p[k].mob.id == id then return true end
    end
    return false
end

windower.raw_register_event('action', function(act)
    if not phalanx_set or not sets[phalanx_set] then return end
    local me = windower.ffxi.get_player()
    if not me then return end
    for _, t in ipairs(act.targets or {}) do
        for _, a in ipairs(t.actions or {}) do
            if a.message == 3 or a.message == 327 then
                local hold = nil
                if phalanx_single[a.param] and t.id == me.id then hold = phalanx_single_time
                elseif phalanx_party[a.param] and in_party(act.actor_id) then hold = phalanx_party_time end
                if hold then
                    phalanx_until = os.clock() + hold
                    windower.send_command('gs c _phalanx; wait ' .. (hold + 0.2) .. '; gs c _phalanx')
                    return
                end
            end
        end
    end
end)

-- Typing /warp, /pdt, /mdt, /hybrid, /idle... runs the toggle (gs c <name>)
windower.raw_register_event('outgoing text', function(original)
    local c = original:lower():match('^/(%a+)%s*$')
    if c == 'warp' or (c and slash_cmds and slash_cmds[c]) then
        windower.send_command('gs c ' .. c)
        return true
    end
end)

-- Running detection: GearSwap has no "moving" flag, so check your position a few times a second
local last_pos, last_check = nil, 0
windower.raw_register_event('prerender', function()
    local now = os.clock()
    if now - last_check < 0.25 then return end
    last_check = now
    local me = windower.ffxi.get_mob_by_target('me')
    if not me then return end
    local moving = last_pos ~= nil and (math.abs(me.x - last_pos.x) + math.abs(me.y - last_pos.y)) > 0.1
    last_pos = { x = me.x, y = me.y }
    if moving ~= Moving then
        Moving = moving
        windower.send_command('gs c _moving')
    end
end)

function precast(spell)
    if ability_base and spell.type == 'JobAbility' then eq(ability_base) end
    if spell.type == 'WeaponSkill' then
        if not eq(ws_map[spell.id] or 'WS') then eq('WS') end
        if buffactive['Mighty Strikes'] and ms_ws[spell.id] then eq('MightyStrikes') end
    elseif spell.action_type == 'Magic' then
        if matches(spell.english, rules.cure) and eq('Precast_Cure') then
        elseif spell.type == 'BardSong' and eq('Precast_Song') then
        else eq('Precast')
        end
        if matches(spell.english, rules.breath) then eq('Breath') end
    elseif spell.action_type == 'Ranged Attack' then
        eq(ranged_set('Preshot'))
        if buffactive['Barrage'] then eq('Barrage') end
        if buffactive['Unlimited Shot'] then eq('UnlimitedShot') end
    elseif spell.type == 'CorsairRoll' or spell.english == 'Double-Up' then
        eq('PhantomRoll')
    elseif spell.type == 'CorsairShot' then
        eq('QuickDraw')
    elseif spell.type == 'Waltz' then
        eq('Waltz')
    elseif spell.type == 'BloodPactRage' or spell.type == 'BloodPactWard' then
        eq('BP_Delay')
    elseif sp_map[spell.english] then
        eq(sp_map[spell.english])
    elseif ja_map[spell.english] then
        eq(ja_map[spell.english])
    end
    if spell.english == 'Call Beast' and jugs and jugs[JugIdx] and not JugSkip[jugs[JugIdx] or ''] then equip({ ammo = jugs[JugIdx] }) end
    if spell.english == 'Bestial Loyalty' and jugs and jugs[LoyalIdx] then equip({ ammo = jugs[LoyalIdx] }) end
end

function midcast(spell)
    -- Utsusemi: Ichi can't replace Ni's shadows: cancel the Copy Image buff first (1, 2, 3, 4+ shadows)
    if spell.english == 'Utsusemi: Ichi' then
        for _, id in ipairs({ 66, 444, 445, 446 }) do
            if buffactive[id] then windower.ffxi.cancel_buff(id) end
        end
    end
    if spell.action_type == 'Ranged Attack' then
        eq(ranged_set('Midshot'))
        if buffactive['Barrage'] then eq('Barrage') end   -- RNG: the AF hands on a Barrage shot
        if buffactive['Unlimited Shot'] then eq('UnlimitedShot') end   -- RNG: your rare ammo on an Unlimited Shot
        return
    end
    if spell.action_type ~= 'Magic' then return end
    local name, skill = spell.english, spell.skill
    if midcast_base then eq(midcast_base) end
    if utsusemi_precast and name:match('^Utsusemi') and eq('Precast') then return end
    for _, ss in ipairs(spell_sets) do
        if matches(name, ss.pats) and eq(ss.set) then
            if ss.obi then obi(spell.element) end          -- BLU magical spells: weather / day / storm obi
            if skill == 'Singing' then song_instrument(name) end
            return
        end
    end
    if matches(name, rules.cure) and late_cure and sets['Cure'] then
        -- stay in the safe set now; Cure potency about 1 second before the cast ends (only if this cast is still going)
        cure_token = (cure_token or 0) + 1
        local wait = (spell.cast_time or 0) * (100 - late_cure.fc) / 100 - late_cure.lead
        if wait <= 0.1 then
            eq('Cure') obi('Light')
        else
            send_command(('wait %.2f; gs c _curelate %d'):format(wait, cure_token))
        end
    elseif matches(name, rules.cure) and eq('Cure') then
        obi('Light')
    elseif name == 'Stoneskin' and eq('Stoneskin') then
    elseif skill == 'Healing Magic' then eq('Healing')
    elseif skill == 'Enhancing Magic' then eq('Enhancing')
    elseif skill == 'Enfeebling Magic' then
        if matches(name, rules.enf_mnd) then
            if not eq('Enfeebling_MND') then eq('Enfeebling_INT') end
        elseif not eq('Enfeebling_INT') then eq('Enfeebling_MND') end
    elseif skill == 'Divine Magic' then
        eq('Divine') obi('Light')
    elseif skill == 'Elemental Magic' then
        if matches(name, rules.ele_dot) and eq('MagicAcc') then
        elseif MB and eq('Nuke_MB') then obi(spell.element)
        else
            if not eq('Nuke') then eq('Nuke_MB') end
            obi(spell.element)
        end
    elseif skill == 'Dark Magic' then
        if matches(name, rules.drain_aspir) and eq('DrainAspir') then obi('Dark')
        else eq('Dark') end
    elseif skill == 'Ninjutsu' then
        eq('Ninjutsu') obi(spell.element)
    elseif skill == 'Singing' then
        if matches(name, rules.song_debuff) then
            if not eq('Songs_Debuff') then eq('Songs_Buff') end
        elseif not eq('Songs_Buff') then eq('Songs_Debuff') end
        song_instrument(name)
    elseif skill == 'Blue Magic' then eq('BlueMagic')
    elseif skill == 'Geomancy' then eq('Geomancy')
    end
end

function aftercast(spell) idle_gear() end

function pet_midcast(spell)
    if spell.type == 'BloodPactRage' or spell.type == 'BloodPactWard' then eq('BloodPact')
    elseif matches(spell.english, rules.pet_breath) then eq('BreathPotency')
    elseif matches(spell.english, rules.pet_magic) and eq('Ready_Magic') then   -- BST: magical / debuff pet move
    elseif sets['Ready'] then eq('Ready') end           -- BST: the pet's Ready / Sic move
end

function pet_aftercast(spell) idle_gear() end
function status_change(new, old) idle_gear() end

function buff_change(name, gain)
    if name == 'Sublimation: Activated' then idle_gear() end
    for _, eb in ipairs(engaged_buffs) do
        if name == eb.buff then idle_gear() end
    end
end

function self_command(command)
    local c = command:lower()
    if c == 'warp' then
        if player.inventory['Instant Warp'] then
            send_command('input /item "Instant Warp" <me>')
            add_to_chat(158, 'Warping with a Scroll of Instant Warp.')
            return
        end
        local bags = { 'inventory', 'wardrobe', 'wardrobe2', 'wardrobe3', 'wardrobe4', 'wardrobe5', 'wardrobe6', 'wardrobe7', 'wardrobe8' }
        for _, bag in ipairs(bags) do
            if player[bag] and player[bag]['Warp Ring'] then
                equip({ left_ring = 'Warp Ring' })
                disable('left_ring')
                add_to_chat(158, 'Warp Ring equipped - using it in 11 seconds.')
                send_command('wait 11; input /item "Warp Ring" <me>; wait 15; gs enable left_ring')
                return
            end
        end
        add_to_chat(167, 'No Scroll of Instant Warp in your inventory and no Warp Ring in Inventory/Wardrobes.')
        return
    end
    local exp_rings = { echad = 'Echad Ring', empress = 'Empress Band', emperor = 'Emperor Band',
                        anniversary = 'Anniversary Ring', decennial = 'Decennial Ring', sprout = 'Sprout Beret' }
    if exp_rings[c] then                                  -- EXP ring / Sprout Beret: equip, wait for it to settle, use it
        local r = exp_rings[c]
        local slot = (c == 'sprout') and 'head' or 'left_ring'
        for _, bag in ipairs({ 'inventory', 'wardrobe', 'wardrobe2', 'wardrobe3', 'wardrobe4', 'wardrobe5', 'wardrobe6', 'wardrobe7', 'wardrobe8' }) do
            if player[bag] and player[bag][r] then
                equip({ [slot] = r })
                disable(slot)
                add_to_chat(158, r .. ' equipped - using it in 8 seconds.')
                send_command('wait 8; input /item "' .. r .. '" <me>; wait 6; gs enable ' .. slot .. '; gs c _phalanx')
                return
            end
        end
        add_to_chat(167, 'No ' .. r .. ' in Inventory/Wardrobes.')
        return
    end
    if c == '_moving' then
        if not midaction() and player.status ~= 'Engaged' then idle_gear() end
        return
    end
    if c == '_phalanx' then
        if not midaction() then idle_gear() end
        return
    end
    if c:match('^_curelate') then                         -- PLD late Cure: the same cast is still going
        if midaction() and tonumber(c:match('%d+')) == cure_token then eq('Cure') obi('Light') end
        return
    end
    if c == 'pdt' or c == 'mdt' or c == 'hybrid' or c == 'acc' or c == 'petonly' or c == 'eva' then
        Mode = (Mode == c) and 'normal' or c
        add_to_chat(158, 'Mode: ' .. Mode)
    elseif c == 'idle' then
        Mode, RefreshOn = 'normal', false
        add_to_chat(158, 'Mode: normal')
    elseif c == 'mb' then
        MB = not MB
        add_to_chat(158, 'Magic Burst: ' .. (MB and 'ON' or 'OFF'))
    elseif c == 'th' then
        TH = not TH
        add_to_chat(158, 'Treasure Hunter: ' .. (TH and 'ON' or 'OFF'))
    elseif c == 'refresh' then
        RefreshOn = not RefreshOn
        add_to_chat(158, 'Refresh idle: ' .. (RefreshOn and 'ON' or 'OFF'))
    elseif c == 'regain' or c == 'reg' then
        RegainOn = not RegainOn
        add_to_chat(158, 'Regain set: ' .. (RegainOn and 'ON' or 'OFF'))
    elseif c == 'learn' then
        LearnOn = not LearnOn
        add_to_chat(158, 'Blue magic learning (AF hands): ' .. (LearnOn and 'ON' or 'OFF'))
    elseif c == 'petranged' then
        PetRangedOn = not PetRangedOn
        add_to_chat(158, 'Automaton gear: ' .. (PetRangedOn and 'RANGED' or 'TANK'))
    elseif c == 'jug' then
        if jugs == nil or #jugs == 0 then add_to_chat(167, 'No jug pets in your bags.') return end
        for _ = 1, #jugs do
            JugIdx = JugIdx % #jugs + 1
            local jn = jugs[JugIdx]
            if not JugSkip[jn] then break end
        end
        local jn = jugs[JugIdx]
        if JugSkip[jn] then add_to_chat(167, 'No jugs for Call Beast.') return end
        add_to_chat(158, 'Call Beast jug: ' .. jugs[JugIdx])
        return
    elseif c == 'loyaljug' then
        if jugs == nil or #jugs == 0 then add_to_chat(167, 'No jug pets in your bags.') return end
        LoyalIdx = LoyalIdx % #jugs + 1
        add_to_chat(158, 'Bestial Loyalty jug: ' .. jugs[LoyalIdx])
        return
    elseif c == 'dw' or c == 'tp' then
        DWOn = not DWOn
        if DWOn then WLock = nil end
        add_to_chat(158, 'Locked weapons: ' .. (DWOn and 'ON' or 'OFF'))
    elseif wset_cmd and wset_cmd[c] then
        local id = wset_cmd[c]
        if WLock == id then WLock = nil; add_to_chat(167, 'Weapons: ' .. wset_name[id] .. ' OFF')
        else WLock = id; DWOn = false; add_to_chat(158, 'Weapons: ' .. wset_name[id]) end
    elseif c == 'weapons' and wset_order and #wset_order > 0 then
        local nxt = wset_order[1]
        for i, id in ipairs(wset_order) do if id == WLock then nxt = wset_order[i + 1] end end
        WLock = nxt
        if WLock then DWOn = false; add_to_chat(158, 'Weapons: ' .. wset_name[WLock]) else add_to_chat(167, 'Weapons: free') end
    elseif c == 'leveling' then
        LevelingOn = not LevelingOn
        add_to_chat(158, 'Leveling gear (level 30 and below): ' .. (LevelingOn and 'ON' or 'OFF'))
    end
    idle_gear()
end
]]);
    if have.DW and have.__lockcmd == 'dw' then
        add('-- /NIN or /DNC: your dual-wield weapons (/dw) go on by themselves; //gs c dw still switches them');
        add('function sub_job_change(new, old)');
        add("    DWOn = (new == 'NIN' or new == 'DNC')");
        add('    if not midaction() then idle_gear() end');
        add('end');
        add('');
    end
    add(actions.own_block());
    return table.concat(o, '\n') .. '\n', #built;
end

local function export_gearswap()
    local abbr = JOBS[ui.job];
    local text, count = build_gearswap(ui.job);
    local fname = string.format('%s_%s.lua', player_name(), abbr);
    imgui.SetClipboardText(text);
    local ok = write_export(export_dir('gearswap'), fname, text);
    msg(string.format('%s GearSwap file exported: %d sets (also copied to clipboard).', abbr, count));
    if ok then msg('  Saved: addons\\yunagearopt\\gearswap\\' .. fname); end
    msg('  Copy it to Windower\\addons\\GearSwap\\data\\' .. fname);
end

----------------------------------------------------------------------------------------------------
-- LuAshitacast export (Ashita: config/addons/luashitacast/CharName_CharId/JOB.lua)
----------------------------------------------------------------------------------------------------
local LAC_SLOT = { main = 'Main', sub = 'Sub', range = 'Range', ammo = 'Ammo', head = 'Head', neck = 'Neck',
    ear1 = 'Ear1', ear2 = 'Ear2', body = 'Body', hands = 'Hands', ring1 = 'Ring1', ring2 = 'Ring2',
    back = 'Back', waist = 'Waist', legs = 'Legs', feet = 'Feet' };
local LAC_ELEMENT = { fire = 'Fire', ice = 'Ice', wind = 'Wind', earth = 'Earth', thunder = 'Thunder',
    water = 'Water', light = 'Light', dark = 'Dark' };

local function player_server_id()
    local ok, id = pcall(function() return AshitaCore:GetMemoryManager():GetParty():GetMemberServerId(0); end);
    return (ok and id) or 0;
end

local function build_lac(job_id)
    local abbr = JOBS[job_id];
    local built, have = {}, {};
    for _, desc in ipairs(actions.export_sets(job_id)) do
        local assign = actions.opt_full(job_id, desc, ui.pins[abbr .. '|' .. desc.id] or {});
        if next(assign) ~= nil and not actions.tod_same(desc, assign, built) then
            table.insert(built, { desc = desc, assign = assign, lv = actions.level_variants(job_id, desc, ui.pins[abbr .. '|' .. desc.id] or {}, assign) });
            have[desc.name] = true;
        end
    end
    actions.pair_sides(built);                                       -- (rings / earrings on one side in every set)
    local R, obis = data.rules or {}, owned_obis();
    local jugs = (abbr == 'BST') and actions.owned_jugs(job_id) or {};
    have.__jugs = #jugs > 0;
    have.__shoot = (actions.SHOOT_ENGAGED[abbr] and have.Midshot) and true or nil;   -- RNG: Midshot when engaged
    have.__lockcmd = ((data.tp_lock_jobs or {})[abbr]) and 'tp' or 'dw';            -- the weapon lock's command
    have.__nohybrid = (data.engaged_dw or {})[abbr] == true;   -- PLD: no /hybrid (TP - Engaged is automatic)
    local o = {};
    local function add(line) table.insert(o, line); end

    add(string.format('-- Generated by YunaGearOpt %s for %s (%s) on %s from the gear you own.', addon.version, player_name(), abbr, os.date('%Y-%m-%d %H:%M')));
    add('-- LuAshitacast profile. Location: Ashita/config/addons/luashitacast/' .. player_name() .. '_' .. player_server_id() .. '/' .. abbr .. '.lua');
    add('-- Commands (type them like normal commands): ' .. table.concat((function() local _, c = actions.slash_cmds(have); local o = {}; for _, x in ipairs(c) do table.insert(o, '/' .. x); end; return o; end)(), ' ') .. ' /warp');
    add('--   (or /lac fwd pdt, /lac fwd idle ... the same toggles)');
    if abbr == 'PUP' then add('-- PUP: while the automaton is out you wear its gear; /lac fwd petranged switches tank / ranged gear'); end
    add('');
    add('local profile = {};');
    add('');
    add('local sets = {');
    for _, b in ipairs(built) do
        add(string.format('    -- %s', b.desc.label));
        add(string.format('    [%q] = {', b.desc.name));
        local covered = covered_slots(b.assign);
        for _, def in ipairs(SLOTS) do
            local c = b.assign[def.key];
            if covered[def.key] then
                add(string.format('        %s = \'displaced\',', LAC_SLOT[def.key]));
            elseif c then
                add(string.format('        %s = %q,', LAC_SLOT[def.key], c.item.name));
            end
        end
        add('    },');
    end
    add('};');
    add('profile.Sets = sets;');
    add('');
    add('-- LEVEL SYNC: below the level a set needs, your best gear for your level goes on top (slots that change only)');
    add('local level_sets = {');
    for _, b in ipairs(built) do
        if b.lv then
            add(string.format('    [%q] = { need = %d,', b.desc.name, b.lv.need));
            for _, e in ipairs(b.lv.list) do
                local parts, covered = {}, covered_slots(e.assign);
                for _, def in ipairs(SLOTS) do
                    local c = e.assign[def.key];
                    if covered[def.key] then table.insert(parts, string.format("%s = 'displaced'", LAC_SLOT[def.key]));
                    elseif c then table.insert(parts, string.format('%s = %q', LAC_SLOT[def.key], c.item.name)); end
                end
                add(string.format('        { %d, { %s } },', e.need, table.concat(parts, ', ')));
            end
            add('    },');
        end
    end
    add('};');
    add('profile.Packer = {};');
    add('');
    add('-- Weaponskill id -> set name');
    add('local ws_map = {');
    for _, b in ipairs(built) do
        if b.desc.kind == 'ws' and b.desc.ws and b.desc.ws.id then
            add(string.format('    [%d] = %q, -- %s', b.desc.ws.id, b.desc.name, b.desc.ws.name));
        end
    end
    for _, m in ipairs(actions.ws_moved(abbr, have)) do
        add(string.format('    [%d] = %q, -- %s', m.id, m.set, m.name));
    end
    add('};');
    add('');
    add('-- Buff-only weaponskill sets (e.g. Mighty Strikes)');
    add('local buff_ws = {');
    for _, b in ipairs(built) do
        local d = b.desc;
        local list = d.ws_only or d.buff_ws;
        if d.buff and list then
            local ids = {};
            for _, wname in ipairs(list) do
                for _, ws in ipairs(data.weaponskills) do
                    if ws.id and ws.name:lower() == wname:lower() then table.insert(ids, string.format('[%d] = true', ws.id)); end
                end
            end
            add(string.format('    { set = %q, buff = %q, ids = { %s } },', d.name, d.buff, table.concat(ids, ', ')));
        end
    end
    add('};');
    add('');
    add('-- Elemental obis you own (WeatherElement already includes storm spells)');
    add('local obis = {');
    local els = {};
    for e in pairs(obis) do table.insert(els, e); end
    table.sort(els);
    for _, e in ipairs(els) do add(string.format('    [%q] = %q,', LAC_ELEMENT[e], obis[e].name)); end
    add('};');
    add('');
    add('-- Sets worn on top of TP while a buff is active (e.g. Counterstance)');
    add('local engaged_buffs = {');
    for _, b in ipairs(built) do
        if b.desc.engaged_buff then add(string.format('    { buff = %q, set = %q, always = %s },', b.desc.engaged_buff, b.desc.name, tostring(b.desc.buff_any == true))); end
    end
    add('};');
    add('');
    add('-- RNG: the gun tells Preshot / Midshot apart from the bow versions');
    add('local gun_range = ' .. (gun_name_for(abbr) and string.format('%q', gun_name_for(abbr)) or 'nil') .. ';');
    add('local shoot_engaged = ' .. tostring(have.__shoot == true) .. ';   -- RNG: ranged gear when engaged (TP set with /NIN or /DNC)');
    add('local mage_sub = { WHM = true, BLM = true, RDM = true, SMN = true, SCH = true, GEO = true };   -- Idle_Mage with these subjobs');
    add('');
    add('-- Job abilities that wear their own set');
    add('local ja_map = {');
    for _, p in ipairs(ja_list(built)) do add(string.format('    [%q] = %q,', p[1], p[2])); end
    add('};');
    add('');
    add('-- 2-hour (SP ability) -> Summit set');
    add('local sp_map = {');
    for _, b in ipairs(built) do
        if b.desc.sp_ability then add(string.format('    [%q] = %q,', b.desc.sp_ability, b.desc.name)); end
    end
    add('};');
    add('');
    add('local rules = {');
    add('    cure        = ' .. lua_list(wild_to_patterns(R.cure)) .. ',');
    add('    enf_mnd     = ' .. lua_list(wild_to_patterns(R.enfeebling_mnd)) .. ',');
    add('    ele_dot     = ' .. lua_list(wild_to_patterns(R.elemental_dot)) .. ',');
    add('    drain_aspir = ' .. lua_list(wild_to_patterns(R.drain_aspir)) .. ',');
    add('    song_debuff = ' .. lua_list(wild_to_patterns(R.song_debuff)) .. ',');
    add('    breath      = ' .. lua_list(wild_to_patterns(R.breath_spells)) .. ',');
    add('    pet_breath  = ' .. lua_list(wild_to_patterns(R.pet_breath)) .. ',');
    add('    pet_magic   = ' .. lua_list(wild_to_patterns(R.pet_magic or '')) .. ',');
    add('};');
    add('local utsusemi_precast = ' .. tostring((data.utsusemi_precast or {})[abbr] == true) .. ';');
    add('');
    add('-- Spells with their own midcast set, and the base set worn first for every spell / ability (tanks)');
    add('local spell_sets = {');
    for _, p in ipairs(spell_set_list(have, abbr)) do
        add(string.format('    { pats = %s, set = %q%s },', lua_list(wild_to_patterns(p[1])), p[2],
            (data.sets[p[2]] or {}).obi and ', obi = true' or ''));
    end
    add('};');
    add('-- SMN: the summoned avatar\'s own idle set');
    add('local avatar_sets = {');
    for _, p in ipairs(actions.avatar_sets(have)) do add(string.format('    [%q] = %q,', p[1], p[2])); end
    add('};');
    add('-- BRD: song types whose own instrument gives a bigger bonus (worn on top of the song set)');
    add('local song_inst = {');
    for _, si in ipairs(actions.song_instruments(job_id, built, have)) do
        add(string.format('    { pats = %s, item = %q },', lua_list(wild_to_patterns(si.pat)), si.name));
    end
    add('};');
    local bm, ba = job_base(data.midcast_base, abbr, have), job_base(data.ability_base, abbr, have);
    add('local midcast_base = ' .. (bm and string.format('%q', bm) or 'nil') .. ';');
    do
        local mm = (s.macros or {})[abbr] or {};
        add(string.format('local macro_book, macro_page = %d, %d;   -- switched to when the profile loads (0 = off)',
            tonumber(mm.book) or 0, tonumber(mm.page) or 0));
    end
    local llc = actions.late_cure_fc(abbr, built, have);
    add('-- PLD: Cures stay in the safe set and swap to Cure potency about 1 second before the cast ends (fc = your Cure fast cast %)');
    add('local late_cure = ' .. (llc and string.format('{ fc = %d, lead = 1.1 }', llc) or 'nil') .. ';   -- lead (+ ~0.4 s LuAshitacast adds itself): seconds before the cast lands');
    add('local ability_base = ' .. (ba and string.format('%q', ba) or 'nil') .. ';');
    add('-- With /NIN or /DNC: your dual-wield pair instead of a set\'s weapons (none picked = weapons left alone)');
    add('local weapon_auto = ' .. tostring(s.weapon_mode == 1 and actions.dw_pair(abbr) ~= nil) .. ';');   -- only with a picked /NIN /DNC pair
    local lpair = (s.weapon_mode == 1) and actions.dw_pair(abbr) or nil;
    add('-- PLD: engaged in TP_Hybrid (TP - Engaged); with /NIN or /DNC in TP (TP - Offense) with the weapon pair');
    add('local engaged_dw = ' .. tostring((data.engaged_dw or {})[abbr] == true and have.TP_Hybrid == true) .. ';');
    add('local dw_pair = ' .. (lpair and string.format('{ Main = %q, Sub = %q }', lpair.main or '', lpair.sub or '') or 'nil')
        .. ';   -- worn instead of a set\'s weapons with /NIN or /DNC');
    add('');
    local prc = data.phalanx_received;
    local function id_set(ids)
        local parts = {};
        for _, id in ipairs(ids or {}) do table.insert(parts, string.format('[%d] = true', id)); end
        return '{ ' .. table.concat(parts, ', ') .. ' }';
    end
    add('-- Phalanx cast on you: wear this set for a few seconds (Phalanx II aimed at you / Phalanx from a party member)');
    add('local phalanx_set = ' .. ((prc and have[prc.set]) and string.format('%q', prc.set) or 'nil') .. ';');
    add('local phalanx_single, phalanx_party = ' .. id_set(prc and prc.single) .. ', ' .. id_set(prc and prc.party) .. ';');
    add(string.format('local phalanx_single_time, phalanx_party_time = %d, %d;',
        (prc and prc.single_time) or 5, (prc and prc.party_time) or 8));
    add('');
    add('-- Toggles you can type as /pdt, /mdt, /hybrid, /idle... (they run /lac fwd <name>)');
    add('local slash_cmds = ' .. actions.slash_cmds(have) .. ';');
    add('-- BST: your jug pets; /jug picks the one Call Beast puts on, /loyaljug the one for Bestial Loyalty');
    add('local jugs, JugIdx, LoyalIdx = ' .. actions.jug_literal(jugs) .. ', ' .. actions.jug_idx('cb', jugs) .. ', ' .. actions.jug_idx('bl', jugs) .. ';');
    add('local JugSkip = ' .. actions.jug_skip_literal() .. ';   -- (Call Beast never uses these: Bestial Loyalty keeps the jug)');
    do
        local wc, wn, wo = actions.wlock_literals(have);
        add('-- Weapon sets: /greataxe (and the others) keeps that set\'s weapons on; again = free; /weapons = the next one');
        add('local WLock, wset_cmd, wset_name, wset_order = nil, ' .. wc .. ', ' .. wn .. ', ' .. wo .. ';');
    end
    add([[
local Mode, MB, TH, RefreshOn, DWOn = 'normal', false, false, false, false;
local RegainOn = false;
local LearnOn = false;                                     -- BLU: /lac fwd learn wears your AF hands on top, to learn blue magic
local PetRangedOn = false;   -- PUP: /lac fwd petranged switches the automaton gear between tank and ranged
local LevelingOn = true;     -- /leveling: your Leveling set while you are level 30 or below

local function matches(name, list)
    for _, p in ipairs(list or {}) do
        if name:match(p) then return true; end
    end
    return false;
end

-- KEEP THESE ITEMS: a slot wearing one of these (put on by your own macro, e.g. /equip ring1 "Warp Ring") is left
-- alone for keep_seconds so you can use it; then your sets take the slot back. Add your own (exact item names).
local keep_items = {
    'Warp Ring', 'Echad Ring', 'Empress Band', 'Emperor Band', 'Anniversary Ring', 'Decennial Ring',
    'Dim. Ring (Holla)', 'Dim. Ring (Dem)', 'Dim. Ring (Mea)', 'Tavnazian Ring', 'Olduum Ring', 'Nexus Cape',
};
local keep_seconds = 30;
local keep_lower, keep_since = {}, {};
for _, n in ipairs(keep_items) do keep_lower[n:lower()] = true; end
local function keep_filter(set)
    local worn = gData.GetEquipment() or {};
    local now, copy = os.clock(), nil;
    for slot in pairs(set) do
        local it = worn[slot];
        local n = it and it.Name;
        if type(n) == 'string' and keep_lower[n:lower()] then
            keep_since[slot] = keep_since[slot] or now;
            if now - keep_since[slot] < keep_seconds then
                if copy == nil then copy = {}; for k, v in pairs(set) do copy[k] = v; end end
                copy[slot] = nil;
            end
        else
            keep_since[slot] = nil;
        end
    end
    return copy or set;
end

local function eq(name)
    local set = sets[name];
    if set == nil then return false; end
    set = keep_filter(set);
    -- /dw ON (or a weapon set like /greataxe): those weapons stay locked, no other set changes Main / Sub
    local lock = WLock or (DWOn and 'DW');
    if lock and name ~= lock then
        local copy = {};
        for k, v in pairs(set) do if k ~= 'Main' and k ~= 'Sub' then copy[k] = v; end end
        gFunc.EquipSet(copy);
        return true;
    end
    -- With /NIN or /DNC (dual wield): your dual-wield pair instead of the set's weapons, or your weapons stay
    if weapon_auto and name ~= 'DW' then
        local sj = gData.GetPlayer().SubJob;
        if sj == 'NIN' or sj == 'DNC' then
            local copy, had = {}, false;
            for k, v in pairs(set) do
                if k ~= 'Main' and k ~= 'Sub' then copy[k] = v; else had = true; end
            end
            if had and dw_pair then
                if dw_pair.Main ~= '' then copy.Main = dw_pair.Main; end
                if dw_pair.Sub ~= '' then copy.Sub = dw_pair.Sub; end
            end
            set = copy;
        end
    end
    gFunc.EquipSet(set);
    return true;
end

-- LEVEL SYNC: below the level a set needs (level sync, leveling, prestige), your best gear for your level goes on top
do
    local eq_full = eq;
    eq = function(name)
        local r = eq_full(name);
        local v = r and level_sets[name];
        if v and #v > 0 then
            local pl = gData.GetPlayer();
            local lv = pl.MainJobSync or pl.MainJobLevel or 99;
            if lv > 0 and lv < v.need then
                local pick = v[#v];
                for _, e in ipairs(v) do if lv >= e[1] then pick = e; break; end end
                gFunc.EquipSet(keep_filter(pick[2]));
            end
        end
        return r;
    end
end

-- Level 30 and below (natural or level sync): your Leveling set goes on top of EVERY set (actions too)
do
    local eq_set = eq;
    eq = function(name)
        local r = eq_set(name);
        if r and name ~= 'Leveling' and LevelingOn and sets['Leveling'] then
            local pl = gData.GetPlayer();
            if (pl.MainJobSync or pl.MainJobLevel or 99) <= 30 then eq_set('Leveling'); end
        end
        return r;
    end
end

local STORMS = { Fire = 'Firestorm', Ice = 'Hailstorm', Wind = 'Windstorm', Earth = 'Sandstorm', Thunder = 'Thunderstorm',
                 Water = 'Rainstorm', Light = 'Aurorastorm', Dark = 'Voidstorm' };
local function obi(element)
    local o = obis[element];
    if o == nil then return; end
    local env = gData.GetEnvironment();
    local storm = STORMS[element] and gData.GetBuffCount(STORMS[element]) > 0;   -- a storm spell on you counts as weather
    if env.WeatherElement == element or env.DayElement == element or storm then gFunc.Equip('Waist', o); end
end

-- BRD: the song type's own instrument (Minuet: Cornette ...) on top of the song set
local function song_instrument(name)
    for _, si in ipairs(song_inst) do
        if matches(name, si.pats) then gFunc.Equip('Range', si.item); return; end
    end
end

local function buff(name) return gData.GetBuffCount(name) > 0; end

-- Gun or bow? (RNG) The Preshot / Midshot set follows the ranged weapon you have equipped
local function ranged_set(base)
    local eqp = gData.GetEquipment();
    local r = eqp and eqp.Range and eqp.Range.Name;
    if gun_range and r == gun_range and sets[base .. '_Gun'] then return base .. '_Gun'; end
    return base;
end

-- /warp: lock the ring slot and let YunaGearOpt pick Instant Warp or the Warp Ring
local warp_until = nil;
local function warp()
    gFunc.Disable('Ring1');
    warp_until = os.time() + 25;
    AshitaCore:GetChatManager():QueueCommand(1, '/ygo warp');
end

-- EXP rings (/echad, /empress, /emperor, /anniversary, /decennial): lock the ring slot, YunaGearOpt equips and uses it
local exp_rings = { echad = true, empress = true, emperor = true, anniversary = true, decennial = true, sprout = true };
local exp_slot = nil;
local function use_exp(c)
    exp_slot = (c == 'sprout') and 'Head' or 'Ring1';  -- (the Sprout Beret is a head piece)
    gFunc.Disable(exp_slot);
    warp_until = os.time() + 15;
    AshitaCore:GetChatManager():QueueCommand(1, '/ygo exp ' .. c);
end

-- Phalanx received (logic from phalanx.lua): reads the action packet and notes when a Phalanx starts on you
local phalanx_until = 0;
local function in_party(id)
    local party = AshitaCore:GetMemoryManager():GetParty();
    for i = 0, 5 do
        if party:GetMemberServerId(i) == id then return true; end
    end
    return false;
end

local function on_action(e)
    if phalanx_set == nil or sets[phalanx_set] == nil then return; end
    local raw, pos, max = e.data_raw, 40, e.size * 8;
    local function bits(n)
        if pos + n >= max then max = 0; return 0; end
        local v = ashita.bits.unpack_be(raw, 0, pos, n);
        pos = pos + n;
        return v;
    end
    local actor = bits(32);
    local targets = bits(6);
    pos = pos + 4;
    bits(4); bits(32); bits(32);                       -- action type, id, recast
    local me = GetPlayerEntity();
    local my_id = me and me.ServerId or 0;
    for _ = 1, targets do
        local target = bits(32);
        local count = bits(4);
        for _ = 1, count do
            bits(5); bits(12); bits(7); bits(3);        -- reaction, animation, effect, knockback
            local param = bits(17);
            local message = bits(10);
            bits(31);
            if bits(1) == 1 then bits(10); bits(17); bits(10); end
            if bits(1) == 1 then bits(10); bits(14); bits(10); end
            if message == 3 or message == 327 then
                if phalanx_single[param] and target == my_id then
                    phalanx_until = os.clock() + phalanx_single_time;
                    return;
                elseif phalanx_party[param] and in_party(actor) then
                    phalanx_until = os.clock() + phalanx_party_time;
                    return;
                end
            end
        end
    end
end

profile.OnLoad = function()
    gSettings.AllowAddSet = false;
    if macro_book > 0 then
        AshitaCore:GetChatManager():QueueCommand(1, '/macro book ' .. macro_book);
        if macro_page > 0 then AshitaCore:GetChatManager():QueueCommand(1, '/macro set ' .. macro_page); end
    end
    ashita.events.register('packet_in', 'ygo_lac_phalanx', function(e)
        if e.id == 0x28 then pcall(on_action, e); end
    end);
    ashita.events.register('command', 'ygo_lac_warp', function(e)
        local c = e.command:lower():match('^/(%a+)%s*$');
        if c == 'warp' then
            e.blocked = true;
            warp();
        elseif c and slash_cmds[c] then
            e.blocked = true;
            AshitaCore:GetChatManager():QueueCommand(1, '/lac fwd ' .. c);
        end
    end);
end

profile.OnUnload = function()
    ashita.events.unregister('command', 'ygo_lac_warp');
    ashita.events.unregister('packet_in', 'ygo_lac_phalanx');
end

profile.HandleCommand = function(args)
    local c = (args[1] or ''):lower();
    if c == 'pdt' or c == 'mdt' or c == 'hybrid' or c == 'acc' or c == 'petonly' or c == 'eva' then
        Mode = (Mode == c) and 'normal' or c;
        gFunc.Message('Mode: ' .. Mode);
    elseif c == 'idle' then
        Mode, RefreshOn = 'normal', false;
        gFunc.Message('Mode: normal');
    elseif c == 'mb' then
        MB = not MB;
        gFunc.Message('Magic Burst: ' .. (MB and 'ON' or 'OFF'));
    elseif c == 'th' then
        TH = not TH;
        gFunc.Message('Treasure Hunter: ' .. (TH and 'ON' or 'OFF'));
    elseif c == 'refresh' then
        RefreshOn = not RefreshOn;
        gFunc.Message('Refresh idle: ' .. (RefreshOn and 'ON' or 'OFF'));
    elseif c == 'regain' or c == 'reg' then
        RegainOn = not RegainOn;
        gFunc.Message('Regain set: ' .. (RegainOn and 'ON' or 'OFF'));
    elseif c == 'learn' then
        LearnOn = not LearnOn;
        gFunc.Message('Blue magic learning (AF hands): ' .. (LearnOn and 'ON' or 'OFF'));
    elseif c == 'petranged' then
        PetRangedOn = not PetRangedOn;
        gFunc.Message('Automaton gear: ' .. (PetRangedOn and 'RANGED' or 'TANK'));
    elseif c == 'jug' then
        if #jugs == 0 then gFunc.Message('No jug pets in your bags.'); return; end
        for _ = 1, #jugs do
            JugIdx = JugIdx % #jugs + 1;
            local jn = jugs[JugIdx];
            if not JugSkip[jn] then break; end
        end
        local jn = jugs[JugIdx];
        if JugSkip[jn] then gFunc.Message('No jugs for Call Beast.'); return; end
        gFunc.Message('Call Beast jug: ' .. jugs[JugIdx]);
    elseif c == 'loyaljug' then
        if #jugs == 0 then gFunc.Message('No jug pets in your bags.'); return; end
        LoyalIdx = LoyalIdx % #jugs + 1;
        gFunc.Message('Bestial Loyalty jug: ' .. jugs[LoyalIdx]);
    elseif c == 'dw' or c == 'tp' then
        DWOn = not DWOn;
        if DWOn then WLock = nil; end
        gFunc.Message('Locked weapons: ' .. (DWOn and 'ON' or 'OFF'));
    elseif wset_cmd[c] then
        local id = wset_cmd[c];
        if WLock == id then WLock = nil; gFunc.Message('Weapons: ' .. wset_name[id] .. ' OFF');
        else WLock = id; DWOn = false; gFunc.Message('Weapons: ' .. wset_name[id]); end
    elseif c == 'weapons' and #wset_order > 0 then
        local nxt = wset_order[1];
        for i, id in ipairs(wset_order) do if id == WLock then nxt = wset_order[i + 1]; end end
        WLock = nxt;
        if WLock then DWOn = false; gFunc.Message('Weapons: ' .. wset_name[WLock]); else gFunc.Message('Weapons: free'); end
    elseif c == 'leveling' then
        LevelingOn = not LevelingOn;
        gFunc.Message('Leveling gear (level 30 and below): ' .. (LevelingOn and 'ON' or 'OFF'));
    elseif exp_rings[c] then
        use_exp(c);
    elseif c == 'warp' then
        warp();
    end
end

profile.HandleDefault = function()
    if warp_until and os.time() >= warp_until then
        gFunc.Enable('Ring1');
        if exp_slot then gFunc.Enable(exp_slot); exp_slot = nil; end
        warp_until = nil;
    end
    local petAction = gData.GetPetAction();
    if petAction ~= nil and petAction.Type ~= nil and petAction.Type:find('Blood Pact') then
        eq('BloodPact');
        return;
    end
    if petAction ~= nil and petAction.Name ~= nil and matches(petAction.Name, rules.pet_breath) and eq('BreathPotency') then
        return;
    end
    if petAction ~= nil and petAction.Name ~= nil and matches(petAction.Name, rules.pet_magic) and eq('Ready_Magic') then return; end
    if petAction ~= nil and eq('Ready') then return; end      -- BST: the pet's Ready / Sic move
    local player = gData.GetPlayer();
    if player.Status == 'Engaged' then
        if Mode == 'pdt' and eq('PDT') then
        elseif Mode == 'mdt' and eq('MDT') then
        elseif Mode == 'hybrid' and eq('TP_Hybrid') then
        elseif Mode == 'acc' and eq('TP_Acc') then
        elseif Mode == 'petonly' and eq('TP_Pet') then
        elseif Mode == 'eva' and eq('Evasion') then
        elseif shoot_engaged and player.SubJob ~= 'NIN' and player.SubJob ~= 'DNC' and eq(ranged_set('Midshot')) then
        elseif engaged_dw and player.SubJob ~= 'NIN' and player.SubJob ~= 'DNC' and eq('TP_Hybrid') then
        elseif not eq('TP') then eq('Idle');
        end
        if TH then eq('TH'); end
        for _, eb in ipairs(engaged_buffs) do
            if buff(eb.buff) then eq(eb.set); end
        end
    elseif player.Status == 'Resting' and sets['Resting'] then
        eq('Resting');
    else
        if Mode == 'pdt' and eq('PDT') then
        elseif Mode == 'mdt' and eq('MDT') then
        elseif Mode == 'eva' and eq('Evasion') then
        elseif RefreshOn and eq('Refresh') then
        elseif player.SubJob == 'NIN' and eq('Idle_NIN') then
        elseif mage_sub[player.SubJob] and eq('Idle_Mage') then
        elseif gData.GetPet() ~= nil and ((avatar_sets[gData.GetPet().Name or ''] and eq(avatar_sets[gData.GetPet().Name or ''])) or eq('Idle_Avatar')) then
        elseif gData.GetPet() ~= nil and PetRangedOn and eq('PetRanged') then
        elseif gData.GetPet() ~= nil and eq('PetTank') then
        elseif (function() local t_ = gData.GetEnvironment().Time or 12; return t_ >= 18 or t_ < 6; end)() and eq('Idle_Night') then   -- (night, 18:00-05:59: the night version of your idle gear)
        else eq('Idle');
        end
        if buff('Sublimation: Activated') then eq('Sublimation'); end
        for _, eb in ipairs(engaged_buffs) do
            if eb.always and buff(eb.buff) then eq(eb.set); end
        end
        if player.IsMoving and sets['Movement'] then eq('Movement'); end
        if player.IsMoving and sets['DesertBoots'] and gData.GetEnvironment().WeatherElement == 'Earth' then eq('DesertBoots'); end
    end
    if RegainOn then eq('Regain'); end               -- /regain: the Regain set on top (idle or engaged)
    if LearnOn then eq('Learn'); end                 -- /learn: BLU's AF hands on top (to learn blue magic)
    if WLock then eq(WLock); elseif DWOn then eq('DW'); end
    -- Level 30 and below (natural or level sync): your leveling gear on top
    if LevelingOn and sets['Leveling'] then
        local pl = gData.GetPlayer();
        if (pl.MainJobSync or pl.MainJobLevel or 99) <= 30 then eq('Leveling'); end
    end
    -- /NIN or /DNC: your weapon pair stays on (no TP lost to weapon swaps)
    local sj = gData.GetPlayer().SubJob;
    if dw_pair and (sj == 'NIN' or sj == 'DNC') then gFunc.EquipSet(dw_pair); end
    if phalanx_set and os.clock() < phalanx_until then eq(phalanx_set); end
end

profile.HandleAbility = function()
    local action = gData.GetAction();
    local name, kind = action.Name or '', action.Type or '';
    if ability_base then eq(ability_base); end
    if kind == 'Corsair Roll' or name == 'Double-Up' then eq('PhantomRoll');
    elseif kind == 'Quick Draw' then eq('QuickDraw');
    elseif kind:find('Blood Pact') then eq('BP_Delay');
    elseif name:find('Waltz') then eq('Waltz');
    elseif sp_map[name] then eq(sp_map[name]);
    elseif ja_map[name] then eq(ja_map[name]);
    end
    if name == 'Call Beast' and jugs[JugIdx] and not JugSkip[jugs[JugIdx] or ''] then gFunc.Equip('Ammo', jugs[JugIdx]); end
    if name == 'Bestial Loyalty' and jugs[LoyalIdx] then gFunc.Equip('Ammo', jugs[LoyalIdx]); end
end

profile.HandleItem = function()
end

profile.HandlePrecast = function()
    local spell = gData.GetAction();
    if matches(spell.Name, rules.cure) and eq('Precast_Cure') then
    elseif spell.Type == 'Bard Song' and eq('Precast_Song') then
    else eq('Precast');
    end
    if matches(spell.Name or '', rules.breath) then eq('Breath'); end
end

profile.HandleMidcast = function()
    local spell = gData.GetAction();
    local name, skill = spell.Name or '', spell.Skill or '';
    -- Utsusemi: Ichi can't replace Ni's shadows: cancel the Copy Image buff first (1, 2, 3, 4+ shadows)
    if name == 'Utsusemi: Ichi' then
        for _, id in ipairs({ 66, 444, 445, 446 }) do
            if gData.GetBuffCount(id) > 0 then
                AshitaCore:GetPacketManager():AddOutgoingPacket(0xF1, { 0xF1, 0x04, 0x00, 0x00, bit.band(id, 0xFF), bit.rshift(id, 8), 0x00, 0x00 });
            end
        end
    end
    if midcast_base then eq(midcast_base); end
    if utsusemi_precast and name:match('^Utsusemi') and eq('Precast') then return; end
    for _, ss in ipairs(spell_sets) do
        if matches(name, ss.pats) and eq(ss.set) then
            if ss.obi then obi(spell.Element); end         -- BLU magical spells: weather / day / storm obi
            if skill == 'Singing' then song_instrument(name); end
            return;
        end
    end
    if matches(name, rules.cure) and late_cure and sets['Cure'] then
        -- the safe set goes on now; the Cure set waits until about 1 second before the cast ends
        if midcast_base and sets[midcast_base] then gFunc.InterimEquipSet(sets[midcast_base]); end
        eq('Cure');
        obi('Light');
        local cast = (spell.CastTime or 0) / 1000 * (100 - late_cure.fc) / 100;
        gFunc.SetMidDelay(math.max(0, cast - late_cure.lead));
    elseif matches(name, rules.cure) and eq('Cure') then
        obi('Light');
    elseif name == 'Stoneskin' and eq('Stoneskin') then
    elseif skill == 'Healing Magic' then eq('Healing');
    elseif skill == 'Enhancing Magic' then eq('Enhancing');
    elseif skill == 'Enfeebling Magic' then
        if matches(name, rules.enf_mnd) then
            if not eq('Enfeebling_MND') then eq('Enfeebling_INT'); end
        elseif not eq('Enfeebling_INT') then eq('Enfeebling_MND'); end
    elseif skill == 'Divine Magic' then
        eq('Divine'); obi('Light');
    elseif skill == 'Elemental Magic' then
        if matches(name, rules.ele_dot) and eq('MagicAcc') then
        elseif MB and eq('Nuke_MB') then obi(spell.Element);
        else
            if not eq('Nuke') then eq('Nuke_MB'); end
            obi(spell.Element);
        end
    elseif skill == 'Dark Magic' then
        if matches(name, rules.drain_aspir) and eq('DrainAspir') then obi('Dark');
        else eq('Dark'); end
    elseif skill == 'Ninjutsu' then
        eq('Ninjutsu'); obi(spell.Element);
    elseif skill == 'Singing' then
        if matches(name, rules.song_debuff) then
            if not eq('Songs_Debuff') then eq('Songs_Buff'); end
        elseif not eq('Songs_Buff') then eq('Songs_Debuff'); end
        song_instrument(name);
    elseif skill == 'Blue Magic' then eq('BlueMagic');
    elseif skill == 'Geomancy' then eq('Geomancy');
    end
end

profile.HandlePreshot = function()
    eq(ranged_set('Preshot'));
    if buff('Barrage') then eq('Barrage'); end
    if buff('Unlimited Shot') then eq('UnlimitedShot'); end
end

profile.HandleMidshot = function()
    eq(ranged_set('Midshot'));
    if buff('Barrage') then eq('Barrage'); end   -- RNG: the AF hands on a Barrage shot
    if buff('Unlimited Shot') then eq('UnlimitedShot'); end   -- RNG: your rare ammo on an Unlimited Shot
end

profile.HandleWeaponskill = function()
    local ws = gData.GetAction();
    if not eq(ws_map[ws.Id] or 'WS') then eq('WS'); end
    for _, bw in ipairs(buff_ws) do
        if buff(bw.buff) and bw.ids[ws.Id] then eq(bw.set); end
    end
end
]]);
    if have.DW and have.__lockcmd == 'dw' then
        add('-- /NIN or /DNC: your dual-wield weapons (/dw) go on by themselves when your subjob changes; /dw still switches them');
        add('local ygo_default, ygo_sub = profile.HandleDefault, nil;');
        add('profile.HandleDefault = function()');
        add('    local sj = gData.GetPlayer().SubJob;');
        add("    if sj ~= ygo_sub then ygo_sub = sj; DWOn = (sj == 'NIN' or sj == 'DNC'); end");
        add('    ygo_default();');
        add('end');
        add('');
    end
    add(actions.own_block());
    add('return profile;');
    return table.concat(o, '\n') .. '\n', #built;
end

-- /ygo lacfolder <name>: LuAshitacast exports go into a subfolder of your character's folder (empty = the folder itself)
function actions.lac_sub()
    local f = tostring(s.lac_folder or ''):gsub('[/\\]+', '\\'):gsub('^[\\%.]+', ''):gsub('[\\]+$', '');
    if f:find('..', 1, true) or f:find(':', 1, true) then return ''; end
    return (f ~= '') and (f .. '\\') or '';
end

local function export_lac()
    local abbr = JOBS[ui.job];
    local text, count = build_lac(ui.job);
    local fname = abbr .. '.lua';
    imgui.SetClipboardText(text);
    local saved = {};
    if write_export(export_dir('lac'), player_name() .. '_' .. fname, text) then
        table.insert(saved, 'addons\\yunagearopt\\lac\\' .. player_name() .. '_' .. fname);
    end
    local install, backup = '', nil;
    pcall(function() install = AshitaCore:GetInstallPath(); end);
    if install ~= '' then
        local folder = player_name() .. '_' .. player_server_id() .. '\\' .. actions.lac_sub();
        folder = folder:gsub('[\\]+$', '');
        local dir = install:gsub('[\\/]+$', '') .. '\\config\\addons\\luashitacast\\' .. folder .. '\\';
        ensure_dir(dir);
        local ok, bak = write_export(dir, fname, text);
        if ok then table.insert(saved, 'config\\addons\\luashitacast\\' .. folder .. '\\' .. fname); end
        if bak then backup = 'config\\addons\\luashitacast\\' .. folder .. '\\' .. bak; end
    end
    msg(string.format('%s LuAshitacast profile exported: %d sets (also copied to clipboard).', abbr, count));
    for _, p in ipairs(saved) do msg('  Saved: ' .. p); end
    if backup then msg('  Your previous ' .. fname .. ' was kept as: ' .. backup); end
end

----------------------------------------------------------------------------------------------------
-- Export confirmation: every export button asks first and can back up the files it will replace
----------------------------------------------------------------------------------------------------
local EXPORTS = {
    xml = { label = 'LegacyAC XML',         run = export_full },
    lac = { label = 'LuAshitacast profile', run = export_lac },
    gs  = { label = 'GearSwap file',        run = export_gearswap },
};

-- Files an export writes: { folder, file name, path shown to the player }
local function export_targets(kind)
    local abbr, name = JOBS[ui.job], player_name();
    local install = '';
    pcall(function() install = AshitaCore:GetInstallPath(); end);
    install = install:gsub('[\\/]+$', '');
    local t = {};
    if kind == 'xml' then
        local f = name .. '_' .. abbr .. '.xml';
        table.insert(t, { base_path() .. 'legacyac\\', f, 'addons\\yunagearopt\\legacyac\\' .. f });
        if install ~= '' then table.insert(t, { install .. '\\config\\LegacyAC\\', f, 'config\\LegacyAC\\' .. f }); end
    elseif kind == 'lac' then
        local f = name .. '_' .. abbr .. '.lua';
        table.insert(t, { base_path() .. 'lac\\', f, 'addons\\yunagearopt\\lac\\' .. f });
        if install ~= '' then
            local folder = (name .. '_' .. player_server_id() .. '\\' .. actions.lac_sub()):gsub('[\\]+$', '');
            table.insert(t, { install .. '\\config\\addons\\luashitacast\\' .. folder .. '\\', abbr .. '.lua',
                              'config\\addons\\luashitacast\\' .. folder .. '\\' .. abbr .. '.lua' });
        end
    else
        local f = name .. '_' .. abbr .. '.lua';
        table.insert(t, { base_path() .. 'gearswap\\', f, 'addons\\yunagearopt\\gearswap\\' .. f });
    end
    return t;
end

local function file_exists(path)
    local f = io.open(path, 'r');
    if f then f:close(); return true; end
    return false;
end

-- Copy every file the export will replace to NAME_backup_<date>.ext in the same folder
local function backup_targets(kind)
    local stamp = os.date('%Y%m%d_%H%M%S');
    for _, t in ipairs(export_targets(kind)) do
        local f = io.open(t[1] .. t[2], 'r');
        if f then
            local old = f:read('*a');
            f:close();
            local base, ext = t[2]:match('^(.*)(%.[^%.]+)$');
            local bak = (base or t[2]) .. '_backup_' .. stamp .. (ext or '');
            if write_file(t[1] .. bak, old) then
                local folder = (t[3]:gsub('[^\\]+$', ''));
                msg('  Backup saved: ' .. folder .. bak);
            end
        end
    end
end

-- After an export, load the new file right away when it's for the job you're on:
-- LegacyAC: /la load (Name_JOB.xml), LuAshitacast: /lac load. GearSwap runs in Windower, so it can't be done from here.
function actions.reload_after_export(kind)
    local abbr = JOBS[ui.job];
    if s.last_export ~= kind then s.last_export = kind; pcall(settings.save); end
    local on_job = player_call(function(p) return p:GetMainJob(); end, 0) == ui.job;
    if kind == 'gs' then
        msg('  In Windower, load it with: //gs reload');
        return;
    end
    if not on_job then
        msg('  You are not on ' .. abbr .. ' right now: it loads by itself when you change to ' .. abbr .. '.');
        return;
    end
    local cm = AshitaCore:GetChatManager();
    if kind == 'xml' then
        local okL, loaded = true, actions.legacyac_loaded();
        if okL and loaded then
            cm:QueueCommand(1, '/la load');
            msg('  LegacyAC reloaded with the new XML.');
        else
            msg('  LegacyAC is not loaded. Load it with: /load legacyac');
        end
    elseif kind == 'lac' then
        cm:QueueCommand(1, '/lac load');
        msg('  LuAshitacast reloaded with the new profile.');
    end
end

-- Export buttons only ask; the popup (drawn with the window) does the export
local function ask_export(kind)
    ui.pending_export, ui.open_export_popup = kind, true;
end


----------------------------------------------------------------------------------------------------
-- Warp: Scroll of Instant Warp if it's in your inventory, otherwise equip the Warp Ring and use it
----------------------------------------------------------------------------------------------------
local timers = {};
local function after(seconds, fn) table.insert(timers, { at = os.time() + seconds, fn = fn }); end
local function run_timers()
    local now = os.time();
    for i = #timers, 1, -1 do
        if now >= timers[i].at then
            local t = table.remove(timers, i);
            pcall(t.fn);
        end
    end
end

-- Is an item with this name in one of these bags?
local function bag_has(name, bag_ids)
    local found = false;
    pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        local res = AshitaCore:GetResourceManager();
        local key = name_key(name);
        for _, cid in ipairs(bag_ids) do
            for i = 0, (inv:GetContainerCountMax(cid) or 0) do
                local it = inv:GetContainerItem(cid, i);
                if it ~= nil and it.Id ~= 0 and it.Id ~= 65535 then
                    local r = res:GetItemById(it.Id);
                    if r and r.Name and name_key(r.Name[1] or '') == key then found = true; return; end
                end
            end
        end
    end);
    return found;
end

-- EXP rings (/echad, /empress... in the exported files, or /ygo exp <name>): equip it, wait for it to settle, use it
actions.EXP_RINGS = { echad = 'Echad Ring', empress = 'Empress Band', emperor = 'Emperor Band',
                      anniversary = 'Anniversary Ring', decennial = 'Decennial Ring', sprout = 'Sprout Beret' };
function actions.use_exp_ring(key)
    local name = actions.EXP_RINGS[(key or ''):lower()];
    if name == nil then msg('Usage: /ygo exp echad | empress | emperor | anniversary | decennial | sprout'); return; end
    if not bag_has(name, { 0, 8, 10, 11, 12, 13, 14, 15, 16 }) then
        msg('No ' .. name .. ' in Inventory/Wardrobes.');
        return;
    end
    local cm = AshitaCore:GetChatManager();
    local slot = (name == 'Sprout Beret') and 'head' or 'ring1';
    cm:QueueCommand(1, '/equip ' .. slot .. ' "' .. name .. '"');
    msg(name .. ' equipped - using it in 8 seconds (it needs to settle first).');
    after(8, function() cm:QueueCommand(1, '/item "' .. name .. '" <me>'); end);
end

local function do_warp()
    local cm = AshitaCore:GetChatManager();
    if bag_has('Instant Warp', { 0 }) then
        cm:QueueCommand(1, '/item "Instant Warp" <me>');
        msg('Warping with a Scroll of Instant Warp.');
        return;
    end
    if bag_has('Warp Ring', { 0, 8, 10, 11, 12, 13, 14, 15, 16 }) then
        cm:QueueCommand(1, '/equip ring1 "Warp Ring"');
        msg('Warp Ring equipped - using it in 11 seconds (the ring needs to settle first).');
        after(11, function() cm:QueueCommand(1, '/item "Warp Ring" <me>'); end);
        return;
    end
    msg('No Scroll of Instant Warp in your inventory and no Warp Ring in Inventory/Wardrobes.');
end

----------------------------------------------------------------------------------------------------
-- Equip the current set in game (/equip commands)
----------------------------------------------------------------------------------------------------
local EQUIP_SLOT = { main = 'main', sub = 'sub', range = 'range', ammo = 'ammo', head = 'head', neck = 'neck',
    ear1 = 'ear1', ear2 = 'ear2', body = 'body', hands = 'hands', ring1 = 'ring1', ring2 = 'ring2',
    back = 'back', waist = 'waist', legs = 'legs', feet = 'feet' };

-- Gear managers paused / back (LegacyAC and LuAshitacast; a command for one that isn't loaded does nothing)
function actions.swaps_pause(on)
    local cm = AshitaCore:GetChatManager();
    if on then cm:QueueCommand(1, '/la disable'); cm:QueueCommand(1, '/lac disable');
    else cm:QueueCommand(1, '/la enable'); cm:QueueCommand(1, '/lac enable'); end
end

-- /nexus: equip the Nexus Cape, wait for it to settle, use it (teleport to your party leader), then your sets come back
function actions.use_nexus()
    if not bag_has('Nexus Cape', { 0, 8, 10, 11, 12, 13, 14, 15, 16 }) then
        msg('No Nexus Cape in Inventory/Wardrobes.');
        return;
    end
    local nl_ = tonumber(player_call(function(p) return p:GetMainJobLevel(); end, 0)) or 0;
    if nl_ > 0 and nl_ < 30 then msg('The Nexus Cape needs level 30.'); return; end
    local cm = AshitaCore:GetChatManager();
    if not ui.crafter then actions.swaps_pause(true); end
    cm:QueueCommand(1, '/equip back "Nexus Cape"');
    ui.nexus_n = (ui.nexus_n or 0) + 1;
    local n = ui.nexus_n;
    msg('Nexus Cape equipped - using it in 32 seconds (the cape needs to settle first). It takes you to your party leader.');
    after(32, function() if ui.nexus_n == n then cm:QueueCommand(1, '/item "Nexus Cape" <me>'); end end);
    after(50, function() if ui.nexus_n == n and not ui.crafter then actions.swaps_pause(false); end end);
end

-- /crafter [craft | off]: the best crafting gear you have for one craft (picked by itself: the craft you have the most
-- gear for, or the one you name once - it is remembered), locked on until /crafter again.
actions.CRAFTS = {
    { key = 'woodworking',  words = { 'woodworking', '%(ww only%)' }, names = { "^carpenter's", "^carver's", "^joiner's", '^jo%. ' } },
    { key = 'goldsmithing', words = { 'goldsmithing', '%(gs only%)' }, names = { "^goldsmith's", '^goldsm%. ', '^toreutic', '^tr%. ', '^shaded' } },
    { key = 'smithing',     words = { '%f[%a]smithing', '%(bs only%)' }, names = { '^blksmith', '^blacksmith', "^smithy's", "^smith's", "^smythe's", '^sm%. ' } },
    { key = 'clothcraft',   words = { 'clothcraft', '%(cc only%)' }, names = { "^weaver's", "^tailor's", "^plaiter's", '^pl%. ', '^magnifying' } },
    { key = 'leathercraft', words = { 'leathercraft', '%(lc only%)' }, names = { "^tanner's", "^beveler's", '^bv%. ' } },
    { key = 'bonecraft',    words = { 'bonecraft', '%(bc only%)' }, names = { '^bonewrk', "^boneworker's", '^bone%. ', "^bonecrafter's", "^ossifier's", '^os%. ', '^protective' } },
    { key = 'alchemy',      words = { 'alchemy', '%(al only%)' }, names = { "^alchemist's", '^alchemst', "^brewer's", '^br%. ' } },
    { key = 'cooking',      words = { 'cooking', '%(co only%)' }, names = { "^culinarian's", '^culin%. ', "^chef's" } },
    { key = 'fishing',      words = { 'fishing', 'fish stamina' }, names = { "^fisher", '^fsh%. ', "^angler's", '^waders', "^mariner's", '^tlahtlamah', '^kachina' } },
    -- gathering: a piece can be for several (Field / Worker / Plain gear), so each is matched on its own
    { key = 'mining',     gather = true, words = { 'mining' }, names = { "^miner's", '^dredger' } },
    { key = 'logging',    gather = true, words = { 'logging' }, names = { "^lumberjack's", '^treefeller' } },
    { key = 'harvesting', gather = true, words = { 'harvesting' }, names = { '^harv%. ', '^agrarian' } },
    { key = 'excavation', gather = true, words = { 'excavation' }, names = { "^excavator's" } },
    { key = 'clamming',   gather = true, words = { 'clamming' }, names = {} },
    { key = 'digging',    gather = true, label = 'Chocobo digging', words = { 'chocobo digging', 'digging bonus' }, names = { '^egg helm' } },
};
function actions.gather_score(c, name, desc)                         -- a gathering piece for activity c (nil = not for it)
    local n, d = name:lower(), desc:lower():gsub('%s+', ' ');
    local hit = false;
    for _, w in ipairs(c.words) do if d:find(w) then hit = true; end end
    for _, w in ipairs(c.names) do if n:find(w) then hit = true; end end
    if not hit then return nil; end
    local sc = 1;
    for v in d:gmatch('surveyor"?%s*%+(%d+)') do sc = sc + 20 * tonumber(v); end
    for v in d:gmatch(c.key .. '%s*%+(%d+)') do sc = sc + 20 * tonumber(v); end
    if d:find('improves') or d:find('reduces') or d:find('enhances') then sc = sc + 10; end
    if d:find('occasionally') then sc = sc + 8; end
    if d:find('increases') then sc = sc + 5; end
    if d:find('slightly') then sc = sc - 4; end
    if d:find('ulbuka') then sc = sc - 3; end                            -- (only in one area)
    return sc;
end
function actions.craft_pool()                                        -- the Crafting set's pieces: craft gear + gathering pieces you own
    local out = {};
    for _, g in ipairs(actions.craft_owned or {}) do out[#out + 1] = g; end
    for _, g in ipairs(owned or {}) do
        local d = (g.desc or ''):lower();
        if g.skill == 48 then out[#out + 1] = g;                      -- (fishing rods and bait, for the Fishing set)
        elseif d:find('mining') or d:find('logging') or d:find('harvesting') or d:find('excavation') or d:find('clamming') or d:find('digging') then
            out[#out + 1] = g;
        end
    end
    return out;
end
function actions.craft_of(name, desc)                                -- which craft a piece is for ('' = every craft, nil = none)
    local n, d = name:lower(), desc:lower();
    for _, c in ipairs(actions.CRAFTS) do
        for _, w in ipairs(c.words) do if d:find(w) then return c.key; end end
        for _, w in ipairs(c.names) do if n:find(w) then return c.key; end end
    end
    if d:find('synthesis') or d:find('synth%.') then return ''; end
    return nil;
end
function actions.craft_score(craft, name, desc)
    for _, c in ipairs(actions.CRAFTS) do
        if c.key == craft and c.gather then return actions.gather_score(c, name, desc); end
    end
    local d = desc:lower();
    if name == 'Chocobo Shirt' or name == 'Portafurnace' then return nil; end
    if d:find('cannot synthesize high') then return nil; end         -- (success rings that stop HQ: left to you)
    local of = actions.craft_of(name, desc);
    if of == nil or (of ~= '' and of ~= craft) or (of == '' and craft == 'fishing') then return nil; end
    local sc = 1;
    for v in d:gmatch('skill%s*%+(%d+)') do sc = sc + 100 * tonumber(v); end
    if d:find('high.quality') then sc = sc + 30; end
    if d:find('success') then sc = sc + 20; end
    if d:find('material loss') then sc = sc + 10; end
    if d:find('skill gain') or d:find('skill is gained') then sc = sc + 5; end
    if d:find('synergy') or d:find('stamina') or d:find('large prey') then sc = sc + 2; end
    return sc;
end
-- Crafting set versions: each craft has up to 5 (/crafter gold 2), each with its own picks: 'ALL|Crafting|<craft>|<n>'
actions.CRAFT_VERSIONS = 5;
function actions.craft_var(craft)
    return math.max(1, math.min(actions.CRAFT_VERSIONS, tonumber((s.craft_var or {})[craft or actions.craft_now()]) or 1));
end
function actions.craft_ctx()
    local craft = actions.craft_now();
    local n = actions.craft_var(craft);
    local key = 'ALL|Crafting|' .. craft .. '|' .. n;
    if ui.pins['ALL|Crafting'] ~= nil and ui.pins[key] == nil and n == 1 then   -- (picks from before versions: kept for this craft)
        ui.pins[key] = ui.pins['ALL|Crafting'];
        ui.pins['ALL|Crafting'] = nil;
        pcall(settings.save);
    end
    return key;
end
function actions.set_craft_var(craft, n)
    s.craft_var = actions.plain(s.craft_var or {});
    s.craft_var[craft] = n;
    ui.dirty = true;
    pcall(settings.save);
end
function actions.craft_now()                                         -- the craft the set is for (picked, or the most gear)
    if s.craft and s.craft ~= 'fishing' then return s.craft; end
    local best, best_n = nil, 0;
    for _, c in ipairs(actions.CRAFTS) do
        local n = 0;
        if c.key == 'fishing' then n = -1; end                      -- (fishing has its own set: /fishing)
        for _, g in ipairs(actions.craft_pool()) do if n >= 0 and actions.craft_score(c.key, g.name, g.desc or '') then n = n + 1; end end
        if n > best_n then best, best_n = c.key, n; end
    end
    return best or 'woodworking';
end
function actions.crafter(arg, fishing, var)
    arg = (arg or ''):lower();
    if tonumber(arg) and not fishing then arg, var = '', arg; end       -- (/crafter 2: version 2 of the craft you're on)
    var = tonumber(var);
    if var and (var < 1 or var > actions.CRAFT_VERSIONS) then
        msg('Crafting set versions go from 1 to ' .. actions.CRAFT_VERSIONS .. ': /crafter <craft> <1-' .. actions.CRAFT_VERSIONS .. '>');
        return;
    end
    local what, cmd = fishing and 'Fishing' or 'Crafting', fishing and '/fishing' or '/crafter';
    local mine = ui.crafter and ((ui.crafter == 'fishing') == (fishing == true));
    if arg == 'off' or (arg == '' and var == nil and mine) then
        if not ui.crafter then msg(what .. ' gear is not on.'); return; end
        ui.crafter = nil;
        actions.swaps_pause(false);
        msg(what .. ' gear OFF: your sets are back (they go on with your next action, or /ygo equip).');
        return;
    end
    if arg ~= '' and not fishing then
        local craft = nil;
        for _, c in ipairs(actions.CRAFTS) do if c.key:sub(1, #arg) == arg then craft = c.key; break; end end
        if craft == 'fishing' then return actions.crafter('', true); end      -- (fishing is its own set now)
        if craft == nil then
            local names = {};
            for _, c in ipairs(actions.CRAFTS) do if c.key ~= 'fishing' then names[#names + 1] = c.key; end end
            msg('Usage: /crafter [' .. table.concat(names, ' | ') .. ' | off] [1-' .. actions.CRAFT_VERSIONS .. ']   (fishing: /fishing)');
            return;
        end
        s.craft, ui.dirty = craft, true;
        pcall(settings.save);
    end
    if var and not fishing then actions.set_craft_var(actions.craft_now(), var); end
    scan();
    local job = main_job();
    local desc = nil;
    for _, d in ipairs(build_sets(job)) do if d.id == what then desc = d; end end
    if desc == nil then return; end
    local ctx = fishing and 'ALL|Fishing' or actions.craft_ctx();
    ui.pins[ctx] = ui.pins[ctx] or {};
    local ok, res = pcall(optimize, job, desc, ui.pins[ctx]);
    if not ok or type(res) ~= 'table' then msg(what .. ' gear: ' .. tostring(res)); return; end
    local cm, names, skipped = AshitaCore:GetChatManager(), {}, {};
    local cmds = {};
    for _, def in ipairs(SLOTS) do
        local c = res[def.key];
        if c and c.item then
            if EQUIP_BAGS[c.item.where] then
                cmds[#cmds + 1] = string.format('/equip %s "%s"', EQUIP_SLOT[def.key], c.item.name);
                names[#names + 1] = c.item.name;
            else
                skipped[#skipped + 1] = c.item.name .. ' (' .. tostring(c.item.where) .. ')';
            end
        end
    end
    if #cmds == 0 then
        if fishing then msg('No fishing gear in Inventory/Wardrobes.'); return; end
        msg('No ' .. actions.craft_now() .. ' gear in Inventory/Wardrobes. Pick a craft: /crafter <craft>, or open /ygo > CRAFTING.');
        return;
    end
    actions.swaps_pause(true);
    ui.crafter = fishing and 'fishing' or actions.craft_now();
    local shown = fishing and 'fishing' or (ui.crafter .. ', set ' .. actions.craft_var(ui.crafter));
    for _, c in ipairs(cmds) do cm:QueueCommand(1, c); end
    msg(what .. ' gear ON (' .. shown .. '): ' .. table.concat(names, ', ') .. '.');
    if #skipped > 0 then msg('  Not equipped (move to Inventory/Wardrobe first): ' .. table.concat(skipped, ', ')); end
    msg('  Gear swaps are paused until ' .. cmd .. ' again. Change pieces in /ygo > CRAFTING > ' .. what .. ' gear.');
end

local function equip_current_set()
    if ui.result == nil or ui.desc == nil then return; end
    local cm = AshitaCore:GetChatManager();
    local count, skipped = 0, {};
    for _, def in ipairs(SLOTS) do
        local c = ui.result[def.key];
        if c then
            if EQUIP_BAGS[c.item.where] then
                cm:QueueCommand(1, string.format('/equip %s "%s"', EQUIP_SLOT[def.key], c.item.name));
                count = count + 1;
            else
                table.insert(skipped, c.item.name .. ' (' .. c.item.where .. ')');
            end
        end
    end
    msg(string.format('Equipping "%s": %d pieces.', ui.desc.name, count));
    if #skipped > 0 then msg('  Not equipped (move to Inventory/Wardrobe first): ' .. table.concat(skipped, ', ')); end
    msg('  Tip: if LegacyAC/an XML is loaded it may swap gear back. Use /la disable to preview, /la enable after.');
end

----------------------------------------------------------------------------------------------------
-- Lockstyle: shows the job's Lockstyle set on your character without wearing it (same packet as
-- LuAshitacast's gFunc.LockStyle). Pieces can be in any bag. Works with LegacyAC, LuAshitacast or nothing.
----------------------------------------------------------------------------------------------------
function look.picks(job_id)
    return ui.pins[JOBS[job_id] .. '|Lockstyle'] or {};
end

-- wait_all: send nothing unless every piece is found (the bags may still be loading); returns found, missing
function look.apply(job_id, quiet, wait_all)
    local picks, packet, count, missing = look.picks(job_id), {}, 0, {};
    for i = 1, 136 do packet[i] = 0; end
    packet[0x05 + 1], packet[0x06 + 1] = 3, 1;
    local ok, err = pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        local res = AshitaCore:GetResourceManager();
        for _, def in ipairs(SLOTS) do
            local pin = picks[def.key];
            if look.slots[def.key] and type(pin) == 'table' and pin.name then
                local key, found = name_key(pin.name), false;
                for cid = 0, 16 do
                    for idx = 1, (inv:GetContainerCountMax(cid) or 0) do
                        local it = inv:GetContainerItem(cid, idx);
                        if it ~= nil and it.Id ~= 0 and it.Id ~= 65535 then
                            local r = res:GetItemById(it.Id);
                            if r and name_key(r.Name[1] or '') == key and bit.band(r.Slots or 0, def.mask) ~= 0 then
                                local at = 8 + count * 8 + 1;
                                packet[at], packet[at + 1], packet[at + 2] = idx, EQUIP_ID[def.key], cid;
                                packet[at + 4], packet[at + 5] = bit.band(it.Id, 0xFF), bit.rshift(it.Id, 8);
                                count, found = count + 1, true;
                                break;
                            end
                        end
                    end
                    if found then break; end
                end
                if not found then table.insert(missing, pin.name); end
            end
        end
        packet[0x04 + 1] = count;
        if wait_all and #missing > 0 then count = 0; return; end    -- not all there yet: try again later
        if count > 0 then
            AshitaCore:GetPacketManager():AddOutgoingPacket(0x53, packet);
            look.on = true;                                    -- ours: keep it through zoning (look.outgoing)
        end
    end);
    if not ok then msg('Lockstyle error: ' .. tostring(err)); return 0, 0; end
    if wait_all and #missing > 0 then return 0, #missing; end
    if count == 0 then
        if not quiet then msg(JOBS[job_id] .. ' has no Lockstyle set yet: pick pieces in the Lockstyle section (or import what you wear).'); end
        return;
    end
    if not quiet then msg(string.format('Lockstyle on: %d pieces (%s).', count, JOBS[job_id])); end
    if #missing > 0 then msg('  Lockstyle pieces not found in your bags: ' .. table.concat(missing, ', ')); end
    return count, #missing;
end

-- The automatic lockstyle (login / job change): waits for the bags to load. Every 3 s, up to `tries` times, it
-- applies only once every piece is found; the last try applies what it has and names what's missing.
function actions.look_when_ready(j, tries)
    if look.job ~= j then return; end                             -- changed job meanwhile
    local last = tries <= 1;
    local ok, found, missing = pcall(look.apply, j, true, not last);
    if not ok or last or ((found or 0) > 0 and (missing or 0) == 0) then return; end
    after(3, function() actions.look_when_ready(j, tries - 1); end);
end

-- Lockstyle turns off when you change job: put it back a few seconds after login / every job change
-- The job's macro book and page (s.macros), sent to the game; nothing when the job has none set
function actions.apply_macros(j)
    local m = (s.macros or {})[JOBS[j] or ''];
    local book, page = tonumber(m and m.book) or 0, tonumber(m and m.page) or 0;
    if book <= 0 then return; end
    local cm = AshitaCore:GetChatManager();
    cm:QueueCommand(1, '/macro book ' .. book);
    if page > 0 then cm:QueueCommand(1, '/macro set ' .. page); end
end

function look.watch()
    local now = os.time();
    if now == look.checked then return; end
    look.checked = now;
    local j = player_call(function(p) return p:GetMainJob(); end, 0);
    local sj = player_call(function(p) return p:GetSubJob(); end, 0);
    if type(j) ~= 'number' or j < 1 or j > #JOBS then return; end
    local main_changed = j ~= look.job;
    if not main_changed and sj == look.sub then return; end       -- (a sub job change also drops the lockstyle)
    look.job, look.sub = j, sj;
    if main_changed then
        after(2, function() if look.job == j then pcall(actions.apply_macros, j); end end);   -- the job's macro book / page
    end
    if next(look.picks(j)) ~= nil then
        after(5, function() actions.look_when_ready(j, 11); end);   -- tries for about 30 s while the bags load
    end
end

-- Zoning: the server keeps the lockstyle, but the game client doesn't know we set it, so right after every zone
-- it sends "lockstyle off" (0x53 mode 0). For 30 seconds after a zone-in (a slow "Downloading data" included) that
-- message is turned into "keep it on" (mode 1), like LuAshitacast does, so the look never drops. Nothing is sent
-- again on zoning: the lockstyle is set on login and job change only. Off by your own /lockstyle off = stays off.
function look.zoned()
    look.zone_until = os.clock() + 30;
end

-- The client's own lockstyle messages (not ours: those are injected)
function look.outgoing(e)
    if e.id ~= 0x53 or e.injected then return; end
    local mode = e.data:byte(0x05 + 1);
    if mode == 0 then
        if look.on and look.zone_until and os.clock() < look.zone_until then
            ashita.bits.pack_be(e.data_modified_raw, 1, 5, 0, 8);    -- "off" after zoning -> "keep it on"
        else
            look.on = false;                                          -- you turned it off yourself
        end
    elseif mode == 3 or mode == 4 then
        look.on = false;                                              -- you set a lockstyle yourself: the client knows it
    end
end


----------------------------------------------------------------------------------------------------
-- UI: theme & helpers
----------------------------------------------------------------------------------------------------
local CATEGORY_ORDER = { 'Melee', 'Weaponskills', 'Precast', 'Magic', 'Abilities', 'Defense & Idle', 'Subjob', 'Crafting' };
local CATEGORY_OF = {
    Idle = 'Defense & Idle', Idle_Night = 'Defense & Idle', Learn = 'Abilities', Regain = 'Melee', Idle_Avatar = 'Defense & Idle', Idle_Carbuncle = 'Defense & Idle', Idle_LightSpirit = 'Defense & Idle', Idle_Dark = 'Defense & Idle', Idle_Fire = 'Defense & Idle', Idle_Ice = 'Defense & Idle', Idle_Wind = 'Defense & Idle', Idle_Earth = 'Defense & Idle', Idle_Thunder = 'Defense & Idle', Idle_Water = 'Defense & Idle', Resting = 'Defense & Idle', PDT = 'Defense & Idle',
    MDT = 'Defense & Idle', Movement = 'Defense & Idle', Enmity = 'Defense & Idle', Idle_NIN = 'Defense & Idle', Idle_Mage = 'Defense & Idle', Tomahawk = 'Abilities', WeaponBash = 'Abilities', Souleater = 'Abilities', UnlimitedShot = 'Abilities', Vallation = 'Abilities', Gambit = 'Abilities', Pflug = 'Abilities', Battuta = 'Abilities',
    Swordplay = 'Abilities', Lunge = 'Abilities', RandomDeal = 'Abilities',
    Precast = 'Precast', Precast_Cure = 'Precast', Precast_Song = 'Precast',
    TH = 'Abilities', Waltz = 'Abilities', Preshot = 'Abilities', Midshot = 'Abilities', QuickDraw = 'Abilities',
    PhantomRoll = 'Abilities', BP_Delay = 'Abilities', BloodPact = 'Abilities',
    Meditate = 'Abilities', Berserk = 'Abilities', Warcry = 'Abilities', Aggressor = 'Abilities', Sublimation = 'Abilities', SP = 'Abilities',
    Counterstance = 'Abilities', Chakra = 'Abilities', Boost = 'Abilities', Focus = 'Abilities',
    PetTank = 'Abilities', PetRanged = 'Abilities', Attachments = 'Abilities',
    DWPAIR = 'Melee', Charm = 'Abilities', Reward = 'Abilities', CallBeast = 'Abilities', BestialLoyalty = 'Abilities', ChiBlast = 'Abilities', Ready = 'Abilities',
    Ready_Magic = 'Abilities', SicReady = 'Abilities', Tame = 'Abilities', Idle_Pet = 'Defense & Idle', SIR = 'Precast',
    Evasion = 'Defense & Idle', HPMax = 'Abilities', Maneuver = 'Abilities', Repair = 'Abilities', Maintenance = 'Abilities',
    Preshot_Gun = 'Abilities', Midshot_Gun = 'Abilities', Refresh = 'Defense & Idle', Idle_Luopan = 'Defense & Idle',
    MightyStrikes = 'Abilities', DW = 'Defense & Idle', GreatAxe = 'Melee', GreatSword = 'Melee', DWSword = 'Melee', DWAxe = 'Melee', Staff = 'Melee',
    Jump = 'Abilities', HighJump = 'Abilities', Angon = 'Abilities', AncientCircle = 'Abilities', SpiritLink = 'Abilities', DragonBreaker = 'Abilities',
    Breath = 'Abilities', BreathPotency = 'Abilities', DesertBoots = 'Defense & Idle',
    PhalanxRcv = 'Abilities', Sentinel = 'Abilities', ShieldBash = 'Abilities', Rampart = 'Abilities', Cover = 'Abilities',
    Steps = 'Abilities', Samba = 'Abilities', Jig = 'Abilities', ViolentFlourish = 'Abilities',
    SneakAttack = 'Abilities', TrickAttack = 'Abilities', Flee = 'Abilities', Steal = 'Abilities', Scavenge = 'Abilities', Sharpshot = 'Abilities', Shadowbind = 'Abilities', Barrage = 'Abilities', NaSpells = 'Magic', RefreshSpell = 'Magic',
    Lockstyle = 'Lockstyle', Leveling = 'Leveling',   -- (not sidebar categories: opened from the header)
    Crafting = 'Crafting', Fishing = 'Crafting', Doom = 'Defense & Idle',
};
local function category(desc)
    if desc.extra then return 'Subjob'; end                         -- (sets for your subjob: their own section)
    if desc.kind == 'tp' then return 'Melee'; end
    if desc.kind == 'ws' then return 'Weaponskills'; end
    return CATEGORY_OF[desc.id] or 'Magic';
end

local function push_theme()
    local cols = {
        { ImGuiCol_WindowBg, C.bg }, { ImGuiCol_ChildBg, { 0, 0, 0, 0 } }, { ImGuiCol_PopupBg, C.popup },
        { ImGuiCol_Border, C.border }, { ImGuiCol_Text, C.text }, { ImGuiCol_TextDisabled, C.muted },
        { ImGuiCol_FrameBg, C.frame }, { ImGuiCol_FrameBgHovered, C.frame_hi }, { ImGuiCol_FrameBgActive, C.frame_hi },
        { ImGuiCol_Button, { 1, 1, 1, 0.035 } }, { ImGuiCol_ButtonHovered, { 1, 1, 1, 0.08 } }, { ImGuiCol_ButtonActive, { 1, 1, 1, 0.12 } },
        { ImGuiCol_Header, { C.gold[1], C.gold[2], C.gold[3], 0.18 } }, { ImGuiCol_HeaderHovered, { 1, 1, 1, 0.05 } },
        { ImGuiCol_HeaderActive, { C.gold[1], C.gold[2], C.gold[3], 0.24 } },
        { ImGuiCol_SliderGrab, C.gold }, { ImGuiCol_SliderGrabActive, C.gold }, { ImGuiCol_CheckMark, C.gold },
        { ImGuiCol_PlotHistogram, C.gold }, { ImGuiCol_Separator, C.line },
        { ImGuiCol_ScrollbarBg, { 0, 0, 0, 0 } }, { ImGuiCol_ScrollbarGrab, { 1, 1, 1, 0.08 } },
        { ImGuiCol_ScrollbarGrabHovered, { 1, 1, 1, 0.16 } }, { ImGuiCol_ScrollbarGrabActive, { 1, 1, 1, 0.22 } },
        { ImGuiCol_TableRowBg, { 0, 0, 0, 0 } },
        -- resizing still works, but no line on the window edge / grip in the corner (the neon corners are the frame)
        { ImGuiCol_ResizeGrip, { 0, 0, 0, 0 } }, { ImGuiCol_ResizeGripHovered, { 0, 0, 0, 0 } },
        { ImGuiCol_ResizeGripActive, { 0, 0, 0, 0 } },
        { ImGuiCol_SeparatorHovered, { 0, 0, 0, 0 } }, { ImGuiCol_SeparatorActive, { 0, 0, 0, 0 } },
    };
    for _, c in ipairs(cols) do imgui.PushStyleColor(c[1], c[2]); end
    local vars = {
        { ImGuiStyleVar_WindowRounding, C.round or 8 }, { ImGuiStyleVar_ChildRounding, 16 }, { ImGuiStyleVar_FrameRounding, 15 },
        { ImGuiStyleVar_GrabRounding, 8 }, { ImGuiStyleVar_PopupRounding, 10 }, { ImGuiStyleVar_ScrollbarRounding, 6 },
        { ImGuiStyleVar_WindowPadding, { 14, 12 } }, { ImGuiStyleVar_FramePadding, { 10, 5 } },
        { ImGuiStyleVar_ItemSpacing, { 8, 6 } }, { ImGuiStyleVar_WindowBorderSize, 0 }, { ImGuiStyleVar_ScrollbarSize, 6 },
        { ImGuiStyleVar_FrameBorderSize, 0 },
    };
    for _, v in ipairs(vars) do imgui.PushStyleVar(v[1], v[2]); end
    return #cols, #vars;
end

local function accent_button(label, size, active)
    if active then
        imgui.PushStyleColor(ImGuiCol_Button, { C.gold[1], C.gold[2], C.gold[3], 0.30 });
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { C.gold[1], C.gold[2], C.gold[3], 0.40 });
        imgui.PushStyleColor(ImGuiCol_ButtonActive, { C.gold[1], C.gold[2], C.gold[3], 0.50 });
        imgui.PushStyleColor(ImGuiCol_Text, { 1, 1, 1, 1 });
    end
    local clicked = imgui.Button(label, size);
    if active then imgui.PopStyleColor(4); end
    return clicked;
end

local function ghost_button(label, size)
    imgui.PushStyleColor(ImGuiCol_Button, { 0, 0, 0, 0 });
    imgui.PushStyleColor(ImGuiCol_Text, C.muted);
    local clicked = imgui.Button(label, size);
    imgui.PopStyleColor(2);
    return clicked;
end

local function title_text(text, scale, color)
    imgui.SetWindowFontScale(scale);
    imgui.TextColored(color or C.text, text);
    imgui.SetWindowFontScale(1.0);
end


local function item_tooltip(item)
    local w = ui.weights or {};
    local lines = { item.name, item.where .. (EQUIP_BAGS[item.where] and '' or '   (move to Inventory/Wardrobe to equip)') };
    -- the item's own text, as the game shows it (DMG / Delay, every stat, its level), then what YGO reads from it
    if (tonumber(item.level) or 0) > 0 then table.insert(lines, 'Lv.' .. item.level); end
    local d = tostring(item.desc or ''):gsub('\r', '');
    if d ~= '' then
        table.insert(lines, '');
        for ln in (d .. '\n'):gmatch('([^\n]*)\n') do if ln ~= '' then table.insert(lines, '   ' .. ln); end end
    end
    table.insert(lines, '');
    local function add_block(title, stats)
        local keys = {};
        for k in pairs(stats) do table.insert(keys, k); end
        if #keys == 0 then return; end
        table.sort(keys, function(a, b) return math.abs(w[a] or 0) > math.abs(w[b] or 0); end);
        table.insert(lines, title);
        for _, k in ipairs(keys) do
            table.insert(lines, string.format('   %-14s %s%s', label_of(k), fmt_num(stats[k]), w[k] and '' or '   (unused here)'));
        end
    end
    add_block('Stats YGO reads', item.base);
    add_block('Augments', item.aug);
    if #item.unknown > 0 then
        local ids = {};
        for _, id in ipairs(item.unknown) do table.insert(ids, tostring(id)); end
        table.insert(lines, 'Unrecognized augment IDs: ' .. table.concat(ids, ', '));
    end
    imgui.SetTooltip((table.concat(lines, '\n'):gsub('%%', '%%%%')));
end

local function set_pin(slot, value, no_save)
    ui.pins[ui.ctx] = ui.pins[ui.ctx] or {};
    ui.pins[ui.ctx][slot] = value;
    ui.dirty = true;
    if not no_save then settings.save(); end
end

local function select_job(i)
    if ui.job ~= i then ui.job, ui.set_idx, ui.dirty = i, 1, true; end
end

----------------------------------------------------------------------------------------------------
-- UI: full window
----------------------------------------------------------------------------------------------------
-- Score quality vs the Best-in-Slot reference: orange = BiS / very good, yellow = good, blue = medium
local TIER_ORANGE = { 1.00, 0.60, 0.20, 1 };
local TIER_YELLOW = { 0.98, 0.86, 0.35, 1 };
local TIER_BLUE   = { 0.45, 0.70, 1.00, 1 };

-- Score color from how close you are to Best in Slot:
-- white -> light blue -> blue -> light yellow -> yellow -> orange
local SCORE_STOPS = {
    { 0.00, { 0.92, 0.93, 0.95, 1 } },   -- white
    { 0.35, { 0.62, 0.80, 1.00, 1 } },   -- light blue
    { 0.55, { 0.35, 0.60, 1.00, 1 } },   -- blue
    { 0.70, { 1.00, 0.93, 0.55, 1 } },   -- light yellow
    { 0.85, { 0.98, 0.82, 0.25, 1 } },   -- yellow
    { 0.95, { 1.00, 0.58, 0.18, 1 } },   -- orange
};

local function tier(ratio)
    if ratio == nil then return C.muted; end
    if ratio <= SCORE_STOPS[1][1] then return SCORE_STOPS[1][2]; end
    for i = 2, #SCORE_STOPS do
        local a, b = SCORE_STOPS[i - 1], SCORE_STOPS[i];
        if ratio <= b[1] then
            local t = (ratio - a[1]) / (b[1] - a[1]);
            return {
                a[2][1] + (b[2][1] - a[2][1]) * t,
                a[2][2] + (b[2][2] - a[2][2]) * t,
                a[2][3] + (b[2][3] - a[2][3]) * t,
                1,
            };
        end
    end
    return SCORE_STOPS[#SCORE_STOPS][2];
end

local function set_ratio()
    if ui.bis == nil or (ui.bis.total or 0) <= 0 then return nil; end
    return math.max(0, (ui.total or 0) / ui.bis.total);
end

local function slot_ratio(key, score)
    local b = ui.bis and ui.bis.assign and ui.bis.assign[key];
    if b == nil or b.score <= 0 then return nil; end
    return math.max(0, score / b.score);
end

local function score_legend(lines)
    table.insert(lines, '');
    table.insert(lines, 'Color: white -> blue -> yellow -> orange as you get closer to Best in Slot.');
    table.insert(lines, 'Orange = Best in Slot or very close to it.');
end

local function owns(name)
    local k = name_key(name);
    for _, it in ipairs(owned) do if name_key(it.name) == k then return true; end end
    return false;
end

-- Width of a button that fits its label
local function text_w(text)
    local ok, a = pcall(imgui.CalcTextSize, text);
    if ok then
        if type(a) == 'number' then return a; end
        if type(a) == 'table' then return a.x or a[1] or (#text * 7); end
    end
    return #text * 7;
end
local function btn_w(text) return math.floor(text_w(text) + 26); end

local function u32(c) return imgui.GetColorU32(c); end

-- A VanaCore-style switch: a pill that is blue and knob-right when on. Returns true when clicked.
-- A small dropdown button: a rounded square (blue tint on hover) with a thin chevron, matching the switches and menus
function actions.chevron_button(id)
    local x, y = imgui.GetCursorScreenPos();
    local w, h = 24, 22;
    local clicked = imgui.InvisibleButton(id, { w, h });
    local hov = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    if hov then dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, 0.10 }), h / 2); end
    local cx, cy = x + w / 2, y + h / 2 + 1;
    local col = u32(hov and { 1, 1, 1, 1 } or C.gold_dim);
    dl:AddLine({ cx - 4.5, cy - 2.5 }, { cx, cy + 2 }, col, 1.6);
    dl:AddLine({ cx, cy + 2 }, { cx + 4.5, cy - 2.5 }, col, 1.6);
    return clicked;
end

-- A stepper:  <  value  >  in one slim box. o = { w = value width, h = height, can_dn, can_up, accent = colour of the value }.
-- Returns -1 / 0 / 1 (the end clicked) and whether the mouse is over it.
function actions.stepper(id, txt, o)
    local h, vw = o.h or 24, o.w or 40;
    local x, y = imgui.GetCursorScreenPos();
    local w = h + vw + h;
    local dl = imgui.GetWindowDrawList();
    local r = math.floor(h * 0.30);
    local res, over = 0, false;
    imgui.InvisibleButton(id .. '_dn', { h, h });
    local hd = imgui.IsItemHovered() and o.can_dn ~= false;
    if imgui.IsItemClicked(0) and o.can_dn ~= false then res = -1; end
    over = over or imgui.IsItemHovered();
    imgui.SameLine(0, 0);
    imgui.InvisibleButton(id .. '_v', { vw, h });
    over = over or imgui.IsItemHovered();
    imgui.SameLine(0, 0);
    imgui.InvisibleButton(id .. '_up', { h, h });
    local hu = imgui.IsItemHovered() and o.can_up ~= false;
    if imgui.IsItemClicked(0) and o.can_up ~= false then res = 1; end
    over = over or imgui.IsItemHovered();
    -- the box: dark glass, a hairline edge (accent while hovered)
    dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, 0.035 }), r);
    if hd then dl:AddRectFilled({ x, y }, { x + h, y + h }, u32({ C.gold[1], C.gold[2], C.gold[3], 0.20 }), r); end
    if hu then dl:AddRectFilled({ x + w - h, y }, { x + w, y + h }, u32({ C.gold[1], C.gold[2], C.gold[3], 0.20 }), r); end
    dl:AddRect({ x, y }, { x + w, y + h }, u32(over and { C.gold[1], C.gold[2], C.gold[3], 0.55 } or { 1, 1, 1, 0.10 }), r);
    -- the chevrons: thin lines, gold, white when hovered, faint at the end of the range
    local cy, a = y + h / 2, math.max(3, h * 0.16);
    local function chev(cx, dir, hov, ok)
        local col = u32(not ok and { C.muted[1], C.muted[2], C.muted[3], 0.30 } or (hov and { 1, 1, 1, 1 } or C.gold_dim));
        dl:AddLine({ cx + dir * a * 0.6, cy - a }, { cx - dir * a * 0.6, cy }, col, 1.6);
        dl:AddLine({ cx - dir * a * 0.6, cy }, { cx + dir * a * 0.6, cy + a }, col, 1.6);
    end
    chev(x + h / 2, 1, hd, o.can_dn ~= false);
    chev(x + w - h / 2, -1, hu, o.can_up ~= false);
    -- the value, centred
    local tw = text_w(txt);
    dl:AddText({ x + h + (vw - tw) / 2, y + (h - imgui.GetTextLineHeight()) / 2 }, u32(o.accent or C.text), txt);
    return res, over;
end
function actions.stepper_w(vw, h) return h + vw + h; end

-- A sidebar section name that folds: the whole row is the button (click = fold / open this section, right-click =
-- fold / open every section). The arrow at the right edge points down while open, right while folded.
function actions.fold_header(key, text, col, icon)
    local pushed = actions.push_kind('b');
    local folded = ui.cat_folded[key];
    local x, y = imgui.GetCursorScreenPos();
    local lh = imgui.GetTextLineHeight();
    local wx = imgui.GetWindowPos();
    if type(wx) == 'table' then wx = wx.x or wx[1]; end
    local w, h = imgui.GetWindowWidth() - 20 - (x - (wx or x)), lh + 8;
    local clicked = imgui.InvisibleButton('##fold_' .. key, { w, h });
    local rclicked = imgui.IsItemClicked(1);
    local hov, held = imgui.IsItemHovered(), imgui.IsItemActive();
    local dl = imgui.GetWindowDrawList();
    if hov then dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, held and 0.09 or 0.045 }), 6); end
    local tc = hov and C.text or (folded and C.gold_dim or col);
    local tx = x + 4;
    if icon then
        actions.cat_icon(dl, icon, x + actions.sc(12), y + h / 2, hov and C.text or C.gold_dim);
        tx = x + actions.sc(28);                                   -- (icon and name apart at any Window scale)
    end
    dl:AddText({ tx, y + 4 }, u32(tc), text);
    local ax, cy = x + w - 17, y + h / 2;
    local c = u32(hov and C.text or (folded and C.gold_dim or col));
    if folded then
        dl:AddTriangleFilled({ ax - 2, cy - 5 }, { ax - 2, cy + 5 }, { ax + 4, cy }, c);
    else
        dl:AddTriangleFilled({ ax - 5, cy - 3 }, { ax + 5, cy - 3 }, { ax, cy + 3 }, c);
    end
    if pushed then imgui.PopFont(); end
    if hov then imgui.SetTooltip((folded and 'Click to show' or 'Click to hide') .. '\nRight-click: fold / open every section'); end
    if clicked then ui.cat_folded[key] = not folded; end
    if rclicked then actions.fold_all(); end
end

-- Fold every section (categories and weaponskill groups), or open them all if they are all folded already
function actions.fold_all()
    local keys = {};
    for _, c in ipairs(CATEGORY_ORDER) do table.insert(keys, c); end
    for _, d in ipairs(ui.sets or {}) do
        if d.ws and d.ws.skill then table.insert(keys, 'ws:' .. d.ws.skill); end
    end
    local any_open = false;
    for _, k in ipairs(keys) do if not ui.cat_folded[k] then any_open = true; break; end end
    for _, k in ipairs(keys) do ui.cat_folded[k] = any_open; end
end

function actions.switch(id, on, w, h, quiet)
    local x, y = imgui.GetCursorScreenPos();
    w, h = w or 38, h or 20;
    local clicked = imgui.InvisibleButton(id, { w, h });
    local hov = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    local bg = on and C.gold or { 0, 0, 0, hov and 0.45 or 0.35 };
    -- quiet (the sidebar's long list): a soft "on", and "off" gets a red edge so a switched-off set stands out
    if quiet and on then bg = { C.gold[1], C.gold[2], C.gold[3], hov and 0.65 or 0.42 }; end
    dl:AddRectFilled({ x, y }, { x + w, y + h }, u32(bg), h / 2);
    if quiet and not on then dl:AddRect({ x, y }, { x + w, y + h }, u32({ C.red[1], C.red[2], C.red[3], 0.75 }), h / 2);
    elseif not on then dl:AddRect({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, 0.12 }), h / 2); end
    local kx = on and (x + w - h / 2) or (x + h / 2);
    dl:AddCircleFilled({ kx, y + h / 2 }, h / 2 - 2, u32({ 1, 1, 1, on and 1 or 0.92 }), 24);
    return clicked;
end

-- A segmented control ("Off | FXAA | SMAA"): one rounded frame, the chosen part lifted. Returns the clicked index.
function actions.segmented(id, labels, current, seg_w)
    local x, y = imgui.GetCursorScreenPos();
    local h = 26;
    local total = #labels * seg_w + 6;
    local dl = imgui.GetWindowDrawList();
    dl:AddRectFilled({ x, y }, { x + total, y + h + 6 }, u32(C.side), 8);
    dl:AddRect({ x, y }, { x + total, y + h + 6 }, u32(C.border), 8);
    local picked = nil;
    imgui.SetCursorScreenPos({ x + 3, y + 3 });
    for i, label in ipairs(labels) do
        if i > 1 then imgui.SameLine(0, 0); end
        local sel = i == current;
        imgui.PushStyleColor(ImGuiCol_Button, sel and C.frame_hi or { 0, 0, 0, 0 });
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, sel and C.frame_hi or { 1, 1, 1, 0.05 });
        imgui.PushStyleColor(ImGuiCol_ButtonActive, C.frame_hi);
        imgui.PushStyleColor(ImGuiCol_Text, sel and C.text or C.muted);
        if imgui.Button(label .. '##' .. id .. i, { seg_w, h }) then picked = i; end
        imgui.PopStyleColor(4);
    end
    return picked;
end

-- The square tile left of a set's title (VanaCore draws an icon there): the set's category initials
function actions.icon_tile(text, cat)
    local x, y = imgui.GetCursorScreenPos();
    local sz = 44;
    local dl = imgui.GetWindowDrawList();
    dl:AddRectFilled({ x, y }, { x + sz, y + sz }, u32({ C.gold[1], C.gold[2], C.gold[3], 0.16 }), 10);
    dl:AddRect({ x, y }, { x + sz, y + sz }, u32({ C.gold[1], C.gold[2], C.gold[3], 0.35 }), 10);
    -- the section's icon (same as in the sidebar, twice the size) instead of letters
    if cat and pcall(actions.cat_icon, dl, cat, x + sz / 2, y + sz / 2, C.gold, 2.0) then
        imgui.Dummy({ sz, sz });
        return;
    end
    imgui.SetWindowFontScale(1.15);
    local tw = imgui.CalcTextSize(text);
    if type(tw) == 'table' then tw = tw.x or tw[1]; end
    imgui.SetCursorScreenPos({ x + (sz - (tw or 16)) / 2, y + sz / 2 - 9 });
    imgui.TextColored(C.gold, text);
    imgui.SetWindowFontScale(1.0);
    imgui.SetCursorScreenPos({ x, y });
    imgui.Dummy({ sz, sz });
end




-- Hairline divider (plain, neutral; the name stays from the old gold version)
local function gold_line(dl, x1, y, x2)
    dl:AddRectFilled({ x1, y }, { x2, y + 1 }, u32(C.line));
end

-- Section title: small, quiet, uppercase - no line, just space around it
local function caption(title)
    imgui.Spacing();
    local pushed = actions.push_kind('b');
    imgui.SetWindowFontScale(pushed and 0.84 or 0.86);
    imgui.SetCursorPosX(imgui.GetCursorPosX() + actions.sc(12));     -- (in line with the rows under it)
    imgui.TextColored({ 1, 1, 1, 0.50 }, title);
    if pushed then imgui.PopFont(); end
    local x2, y2 = nil, nil;
    if type(x2) == 'table' then x2, y2 = x2.x or x2[1], x2.y or x2[2]; end
    local wx = imgui.GetWindowPos();
    if type(wx) == 'table' then wx = wx.x or wx[1]; end
    if x2 and y2 and wx then
        local right = wx + imgui.GetWindowWidth() - 14;
        if right > x2 + 12 then
            imgui.GetWindowDrawList():AddRectFilled({ x2 + 10, y2 - 7 }, { right, y2 - 6 }, u32(C.line));
        end
    end
    imgui.SetWindowFontScale(1.0);
end

-- Job roles (shown in the job button tooltip); the current job is solid gold
local ROLE = { WAR = 'Melee', MNK = 'Melee', THF = 'Melee', DRK = 'Melee', BST = 'Melee', SAM = 'Melee', NIN = 'Melee',
               DRG = 'Melee', DNC = 'Melee', BLU = 'Melee', PUP = 'Melee', PLD = 'Tank', RUN = 'Tank',
               WHM = 'Healer', SCH = 'Healer', BLM = 'Mage', SMN = 'Mage', RDM = 'Mage', GEO = 'Mage',
               BRD = 'Support', COR = 'Support', RNG = 'Ranged' };
local function job_button(i, abbr, size)
    if i == ui.job then return accent_button(abbr .. '##j', size, true); end
    -- Plain: neutral text, a soft hover; only the selected job is gold
    imgui.PushStyleColor(ImGuiCol_Button, { 1, 1, 1, 0.03 });
    imgui.PushStyleColor(ImGuiCol_ButtonHovered, { 1, 1, 1, 0.08 });
    imgui.PushStyleColor(ImGuiCol_ButtonActive, { 1, 1, 1, 0.12 });
    imgui.PushStyleColor(ImGuiCol_Text, { C.text[1], C.text[2], C.text[3], 0.78 });
    local clicked = imgui.Button(abbr .. '##j', size);
    imgui.PopStyleColor(4);
    return clicked;
end

-- Living header logos. Everything is drawn over / behind the two pictures with the draw list (soft circles and
-- little four-point stars), so there are no extra images. Positions are fractions of each picture.
function actions.fx_time()
    local ok, t = pcall(imgui.GetTime);
    return (ok and type(t) == 'number') and t or os.clock();
end

-- A soft round glow: a few stacked circles, faint at the edge and brighter in the middle
function actions.fx_glow(dl, cx, cy, r, col, a)
    for i = 4, 1, -1 do
        dl:AddCircleFilled({ cx, cy }, r * i / 4, u32({ col[1], col[2], col[3], a * 0.32 }), 24);
    end
end

-- A four-point twinkle star
function actions.fx_star(dl, cx, cy, sz, a)
    local c, k = u32({ 1, 1, 0.92, a }), sz * 0.22;
    dl:AddTriangleFilled({ cx - sz, cy }, { cx, cy - k }, { cx, cy + k }, c);
    dl:AddTriangleFilled({ cx + sz, cy }, { cx, cy + k }, { cx, cy - k }, c);
    dl:AddTriangleFilled({ cx, cy - sz }, { cx + k, cy }, { cx - k, cy }, c);
    dl:AddTriangleFilled({ cx, cy + sz }, { cx - k, cy }, { cx + k, cy }, c);
end

-- Twinkle strength for a star with its own rhythm: mostly off, a short bright flash
function actions.fx_twinkle(t, speed, phase)
    local v = math.max(0, math.sin(t * speed + phase));
    return v * v * v;
end

-- VanaCore: the picture floats up and down; behind it the crystal breathes blue; the pom-pom glows; sparkles
function actions.fx_vanacore_back(dl, x, y, w, h, hov)
    local t = actions.fx_time();
    local p = 0.5 + 0.5 * math.sin(t * 1.6);
    actions.fx_glow(dl, x + 0.42 * w, y + 0.47 * h, w * (0.36 + 0.04 * p), { 0.35, 0.65, 1.0 }, (hov and 0.22 or 0.10) + 0.08 * p);
end

function actions.fx_vanacore_front(dl, x, y, w, h, hov)
    local t = actions.fx_time();
    actions.fx_glow(dl, x + 0.72 * w, y + 0.19 * h, w * 0.07, { 1.0, 0.35, 0.30 }, 0.10 + 0.08 * math.sin(t * 3.0));
    for _, st in ipairs({ { 0.26, 0.22, 1.2, 0.5 }, { 0.56, 0.60, 1.0, 2.6 }, { 0.30, 0.74, 1.4, 4.4 }, { 0.48, 0.12, 0.8, 1.7 } }) do
        local a = actions.fx_twinkle(t, st[3] * (hov and 1.8 or 1), st[4]);
        if a > 0.04 then actions.fx_star(dl, x + st[1] * w, y + st[2] * h, 2 + 3 * a, a); end
    end
end

-- The title, letter by letter: YUNA in white, GEAROPT flowing between periwinkle and ice blue, a light sweep across
-- both words every 6 seconds (every 2.5 while the mouse is on it) that ends with a little star at the T
function actions.fx_title(dl)
    local t = actions.fx_time();
    local full = 'YUNA GEAROPT';
    imgui.SetWindowFontScale(1.5);
    local x0, y0 = imgui.GetCursorScreenPos();
    local tw, lh = text_w(full), imgui.GetTextLineHeight();
    local period = ui.title_hov and 2.5 or 6;
    local ph = t % period;
    local sweep = ph < 1.1 and (ph / 1.1) * (tw + 40) - 20 or nil;
    for i = 1, #full do
        local ch = full:sub(i, i);
        if ch ~= ' ' then
            local cx = x0 + text_w(full:sub(1, i - 1));
            local col = C.text;
            if i > 5 then                                     -- GEAROPT: a slow colour wave through the letters
                local u = 0.5 + 0.5 * math.sin(t * 1.2 - i * 0.45);
                col = actions.wave(u);
            end
            local k = sweep and math.max(0, 1 - math.abs(cx + text_w(ch) / 2 - x0 - sweep) / 22) or 0;
            dl:AddText({ cx, y0 }, u32({ col[1] + (1 - col[1]) * k, col[2] + (1 - col[2]) * k, col[3] + (1 - col[3]) * k, 1 }), ch);
        end
    end
    if ph >= 1.1 and ph < 1.6 then                            -- the sweep's end: a quick star by the T
        local a = 1 - (ph - 1.1) / 0.5;
        actions.fx_star(dl, x0 + tw + 5, y0 + lh * 0.22, 2 + 5 * a, a);
    end
    imgui.Dummy({ tw, lh });
    ui.title_hov = imgui.IsItemHovered();
    imgui.SetWindowFontScale(1.0);
end

-- Samurai logo: a breathing blue glow behind him, a glint that runs down the katana every few seconds and flashes at
-- the tip, the eyes lighting up now and then. Hover = brighter, faster glint (and the slash, fx_slash).
function actions.fx_ygo_back(dl, x, y, w, h, hov)
    local t = actions.fx_time();
    local p = 0.5 + 0.5 * math.sin(t * 1.4);
    actions.fx_glow(dl, x + 0.50 * w, y + 0.48 * h, w * (0.40 + 0.03 * p), C.fx and { C.gold[1], C.gold[2], C.gold[3] } or { 0.35, 0.50, 1.0 }, (hov and 0.20 or 0.08) + 0.07 * p);
end

function actions.fx_ygo_front(dl, x, y, w, h, hov)
    local t = actions.fx_time();
    local function at(fx, fy) return x + fx * w, y + fy * h; end
    -- the glint along the blade (guard -> tip)
    local period = hov and 2.2 or 4.5;
    local ph = t % period;
    if ph < 0.55 then
        local u = ph / 0.55;
        local gx, gy = at(0.263 + (0.958 - 0.263) * u, 0.373 + (0.884 - 0.373) * u);
        actions.fx_glow(dl, gx, gy, w * 0.05, { 0.80, 0.88, 1.0 }, 0.55);
        dl:AddCircleFilled({ gx, gy }, w * 0.012, u32({ 1, 1, 1, 0.9 }), 12);
    elseif ph < 0.95 then
        local a = 1 - (ph - 0.55) / 0.4;
        local tx, ty = at(0.958, 0.884);
        actions.fx_star(dl, tx, ty, 3 + 6 * a, a);
    end
    -- the eyes
    local eph = (t + 2.0) % 6;
    local e = eph < 0.6 and math.sin(eph / 0.6 * math.pi) or 0;
    if hov then e = math.max(e, 0.6); end
    if e > 0.02 then
        local ex, ey = at(0.635, 0.237);
        actions.fx_glow(dl, ex, ey, w * 0.03, { 1.0, 0.15, 0.12 }, e * 0.8);   -- the red eyes under the hat
    end
end

-- Blood running off the katana: drops swell on the blade's edge (two spots along it and the tip), fall and leave a
-- tiny splash, each spot on its own rhythm so the blade keeps dripping. Positions are fractions of the logo picture.
actions.DRIPS = { { 0.958, 0.884, 0.0, 0.14 }, { 0.70, 0.705, 0.9, 0.24 }, { 0.50, 0.565, 1.8, 0.30 } };
function actions.fx_blood(dl, x, y, w, h)
    local t = actions.fx_time();
    local red = { 0.66, 0.05, 0.07 };
    local function col(a) return u32({ red[1], red[2], red[3], a }); end
    for _, d in ipairs(actions.DRIPS) do
        local tx, ty = x + d[1] * w, y + d[2] * h + w * 0.012;      -- just under the blade's edge
        local land = ty + d[4] * h;
        local ph = (t + d[3]) % 2.7;
        if ph < 1.2 then                                          -- swelling on the edge
            local r = w * (0.004 + 0.008 * ph / 1.2);
            dl:AddLine({ tx, ty - r }, { tx, ty + r }, col(0.9), r * 0.9);
            dl:AddCircleFilled({ tx, ty + r * 1.2 }, r, col(0.92), 12);
        elseif ph < 1.65 then                                     -- falling (speeding up)
            local u = (ph - 1.2) / 0.45;
            local fy = ty + w * 0.015 + (land - ty - w * 0.015) * u * u;
            dl:AddCircleFilled({ tx, fy }, w * 0.011, col(0.92), 12);
            dl:AddCircleFilled({ tx, fy - w * 0.011 }, w * 0.006, col(0.8), 10);
        elseif ph < 2.4 then                                      -- tiny splash, fading
            local a = 1 - (ph - 1.65) / 0.75;
            dl:AddCircleFilled({ tx, land }, w * 0.010, col(0.85 * a), 12);
            for _, f in ipairs({ { -1.0, -0.5 }, { 1.1, -0.6 }, { -1.8, 0.1 }, { 1.7, 0.2 } }) do
                dl:AddCircleFilled({ tx + f[1] * w * 0.018, land + f[2] * w * 0.011 }, w * 0.0045, col(0.75 * a), 8);
            end
        end
    end
end

-- Hover the samurai: a sword slash sweeps across him (a bright arc that grows and fades) and blood bursts from the
-- cut, falling and fading. Started by setting ui.slash_t; about 1.3 seconds long.
actions.SLASH_DROPS = { { -2.4, 0.9 }, { -1.9, 1.3 }, { -1.3, 1.1 }, { -0.8, 1.5 }, { -0.4, 0.8 }, { 0.1, 1.2 }, { 0.5, 1.4 },
                        { 0.9, 0.9 }, { 1.4, 1.2 }, { -2.8, 0.7 }, { -1.6, 0.6 }, { 0.3, 0.6 }, { -1.0, 1.7 }, { -2.1, 1.6 } };
function actions.fx_slash(dl, x, y, w, h)
    if ui.slash_t == nil then return; end
    local age = actions.fx_time() - ui.slash_t;
    if age > 1.3 then ui.slash_t = nil; return; end
    -- the arc: from top right, curving down across the body to the bottom left
    local function P(u)
        local ax, ay, cx, cy, bx, by = 1.02, 0.10, 0.62, 0.42, 0.02, 0.86;
        local v = 1 - u;
        return x + (v * v * ax + 2 * v * u * cx + u * u * bx) * w, y + (v * v * ay + 2 * v * u * cy + u * u * by) * h;
    end
    local head = math.min(1, age / 0.16);                  -- the blade sweeps through in 0.16 s
    local fade = age < 0.16 and 1 or math.max(0, 1 - (age - 0.16) / 0.30);
    if fade > 0 then
        local tail = math.max(0, head - 0.75);
        local n = 16;
        local px, py = P(tail);
        for k = 1, n do
            local u = tail + (head - tail) * k / n;
            local qx, qy = P(u);
            local f = k / n;                               -- thicker and brighter towards the leading edge
            dl:AddLine({ px, py }, { qx, qy }, u32({ 0.55 + 0.45 * f, 0.70 + 0.30 * f, 1, (0.25 + 0.75 * f) * fade }), 1 + 6 * f * fade);
            px, py = qx, qy;
        end
        local hx, hy = P(head);
        actions.fx_glow(dl, hx, hy, w * 0.06, { 0.85, 0.92, 1.0 }, 0.6 * fade);
    end
    -- the cut: a thin red line along the arc, fading
    if age > 0.10 and age < 1.0 then
        local a = age < 0.3 and 1 or math.max(0, 1 - (age - 0.3) / 0.7);
        local px, py = P(0.12);
        for k = 1, 12 do
            local qx, qy = P(0.12 + 0.76 * k / 12);
            dl:AddLine({ px, py }, { qx, qy }, u32({ 0.70, 0.04, 0.07, 0.85 * a }), 2.2);
            px, py = qx, qy;
        end
    end
    -- the blood burst from the middle of the cut: drops fly out, fall with gravity and fade
    if age > 0.10 then
        local dt = age - 0.10;
        local ox, oy = P(0.45);
        local a = math.max(0, 1 - dt / 1.1);
        for i, d in ipairs(actions.SLASH_DROPS) do
            local sp = w * (0.55 + 0.35 * d[2]) * (0.8 + 0.05 * (i % 4));
            local vx, vy = math.cos(d[1]) * sp, math.sin(d[1]) * sp;
            local dx, dy = ox + vx * dt, oy + vy * dt + 0.5 * (w * 3.2) * dt * dt;
            local r = w * (0.010 + 0.006 * (i % 3)) * (1 - 0.4 * math.min(1, dt));
            dl:AddCircleFilled({ dx, dy }, r, u32({ 0.68, 0.04, 0.07, 0.92 * a }), 10);
        end
    end
end

-- Open a web page in the player's browser with Ashita's own function (no direct Windows calls). If it isn't there
-- or fails, the link goes to the clipboard and a chat line says so.
function actions.open_url(url)
    if type(url) ~= 'string' or not url:match('^https://') then return false; end
    local ok = false;
    if ashita and ashita.misc and type(ashita.misc.open_url) == 'function' then
        ok = pcall(ashita.misc.open_url, url);
    end
    if not ok then
        pcall(imgui.SetClipboardText, url);
        msg('Link copied to your clipboard: ' .. url .. '  (paste it in your browser)');
    end
    return ok;
end

-- LOCKSTYLE <JOB> and LEVELING side by side in the middle of the header
function actions.draw_header_pills(w, xl, xr)
    local ls, lv;
    for i, d in ipairs(ui.sets) do
        if d.lockstyle then ls = i; elseif d.leveling then lv = i; end
    end
    imgui.SetWindowFontScale(1.12);
    local w1 = text_w('LOCKSTYLE  ' .. JOBS[ui.job]) + 28;
    local w2 = text_w('LEVELING') + 28;
    imgui.SetWindowFontScale(1.0);
    local gap = 14;
    local total = (ls and w1 or 0) + (lv and w2 or 0) + ((ls and lv) and gap or 0);
    local x = math.floor((w - total) / 2);
    if xl and xr then x = math.floor(math.max(xl, xl + (xr - xl - total) / 2)); end   -- (Big screen layout: in the free space)
    if ls then
        actions.draw_lockstyle_text(ls, x + w1 - 14);
        x = x + w1 + gap;
    end
    if lv then
        actions.draw_lockstyle_text(lv, x + w2 - 14, nil, { label = 'LEVELING', id = '##ygo_leveling',
            tip = 'Your ' .. JOBS[ui.job] .. ' leveling gear (Destrier Beret, Reraise gear...).\n'
                .. 'Your exported file wears it on top of everything while you are level 30 or below\n'
                .. '(natural or level sync). In game, /leveling turns it off and on.' });
    end
end

-- "LOCKSTYLE <JOB>" as text in the GEAROPT style: letters flowing periwinkle <-> ice blue; brighter with an underline
-- on hover; white while you're in the lockstyle view. Ends at right_x; returns where it starts (for the heart).
-- o (optional): another pill in the same style - o.label, o.id, o.tip (LEVELING).
function actions.draw_lockstyle_text(idx, right_x, center_w, o)
    o = o or {};
    local label = o.label or ('LOCKSTYLE  ' .. JOBS[ui.job]);
    local in_look = idx == ui.set_idx;
    imgui.SetWindowFontScale(1.12);
    local tw, lh = text_w(label), imgui.GetTextLineHeight();
    local px, py = 14, 6;                                         -- the pill's padding around the text
    local x0 = center_w and math.floor((center_w - tw) / 2) or (right_x - tw);
    imgui.SetCursorPos({ x0 - px, 56 - lh / 2 - py });
    local bx, by = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton(o.id or '##ygo_look', { tw + px * 2, lh + py * 2 });
    local hov, held = imgui.IsItemHovered(), imgui.IsItemActive();
    local dl = imgui.GetWindowDrawList();
    -- the pill: faint fill + thin outline; brighter on hover, solid-ish while you're in the lockstyle view
    local pr = (lh + py * 2) / 2;
    local fill = in_look and 0.30 or (held and 0.24 or (hov and 0.16 or 0.07));
    local edge = in_look and 0.95 or (hov and 0.85 or 0.45);
    dl:AddRectFilled({ bx, by }, { bx + tw + px * 2, by + lh + py * 2 }, u32({ C.gold[1], C.gold[2], C.gold[3], fill }), pr);
    dl:AddRect({ bx, by }, { bx + tw + px * 2, by + lh + py * 2 }, u32({ C.gold[1], C.gold[2], C.gold[3], edge }), pr);
    local x, y = bx + px, by + py;
    local t = actions.fx_time();
    for i = 1, #label do
        local ch = label:sub(i, i);
        if ch ~= ' ' then
            local cx = x + text_w(label:sub(1, i - 1));
            local col;
            if in_look then
                col = { 1, 1, 1, 1 };
            else
                local u = 0.5 + 0.5 * math.sin(t * 1.2 - i * 0.45);
                col = actions.wave(u);
                if hov then col = { col[1] + (1 - col[1]) * 0.35, col[2] + (1 - col[2]) * 0.35, 1, 1 }; end
            end
            dl:AddText({ cx, y }, u32(col), ch);
        end
    end
    imgui.SetWindowFontScale(1.0);
    if clicked and not in_look then ui.set_idx, ui.dirty = idx, true; end
    if hov then
        imgui.SetTooltip(o.tip or ('Pick the look you want for ' .. JOBS[ui.job] .. ' (or IMPORT EQUIPPED).\nIt locks on by itself after login and every job change.'));
    end
    return x0 - px;
end

-- The support button (Ko-fi): "SUPPORT" as text in the LOCKSTYLE style but warm (letters flowing gold <-> pink),
-- a shine sweeping across every few seconds that ends in a little sparkle; hover = brighter, underline, shine more
-- often. Hidden without a link. right_x = where it ends (header coordinates).
function actions.draw_support(right_x)
    local url = data and data.support_url or '';
    if url == '' then return right_x; end
    local label = 'SUPPORT';
    imgui.SetWindowFontScale(1.12);
    local tw, lh = text_w(label), imgui.GetTextLineHeight();
    imgui.SetCursorPos({ right_x - tw, 56 - lh / 2 });
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton('##ygo_support', { tw, lh });
    local hov = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    local t = actions.fx_time();
    local period = hov and 1.6 or 4.0;
    local ph = t % period;
    local sweep = ph < 0.8 and (ph / 0.8) * (tw + 30) - 15 or nil;
    local gold, pink = { 1.0, 0.80, 0.42 }, { 1.0, 0.45, 0.62 };
    for i = 1, #label do
        local ch = label:sub(i, i);
        local cx = x + text_w(label:sub(1, i - 1));
        local u = 0.5 + 0.5 * math.sin(t * 1.4 - i * 0.55);
        local col = { gold[1] + (pink[1] - gold[1]) * u, gold[2] + (pink[2] - gold[2]) * u, gold[3] + (pink[3] - gold[3]) * u };
        if hov then col = { col[1] + (1 - col[1]) * 0.25, col[2] + (1 - col[2]) * 0.25, col[3] + (1 - col[3]) * 0.25 }; end
        local k = sweep and math.max(0, 1 - math.abs(cx + text_w(ch) / 2 - x - sweep) / 18) or 0;
        dl:AddText({ cx, y }, u32({ col[1] + (1 - col[1]) * k, col[2] + (1 - col[2]) * k, col[3] + (1 - col[3]) * k, 1 }), ch);
    end
    if ph >= 0.8 and ph < 1.25 then                       -- the sweep's end: a quick sparkle
        local a = 1 - (ph - 0.8) / 0.45;
        actions.fx_star(dl, x + tw + 4, y + lh * 0.2, 2 + 4 * a, a);
    end
    if hov then dl:AddLine({ x, y + lh + 1 }, { x + tw, y + lh + 1 }, u32({ pink[1], pink[2], pink[3], 0.9 }), 1.5); end
    imgui.SetWindowFontScale(1.0);
    if hov then imgui.SetTooltip('Thank you for using YunaGearOpt!\nClick to support YunasXI on Ko-fi.'); end
    if clicked then actions.open_url(url); end
    return right_x - tw;
end

-- "Rescan gear" (top of the sidebar): a thin 1 px edge, a small refresh icon and the label, centred; brighter on hover
function actions.rescan_button(w, h)
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton('##ygo_rescan', { w, h });
    local hov, held = imgui.IsItemHovered(), imgui.IsItemActive();
    local dl = imgui.GetWindowDrawList();
    dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, held and 0.14 or (hov and 0.10 or 0.06) }), h / 2);   -- (a glass chip)
    dl:AddRect({ x, y }, { x + w, y + h }, u32({ C.gold[1], C.gold[2], C.gold[3], hov and 0.80 or 0.35 }), h / 2);
    local label = 'Rescan gear';
    local tw, lh = text_w(label), imgui.GetTextLineHeight();
    local total = 14 + 8 + tw;
    local ix, iy = x + (w - total) / 2 + 7, y + h / 2;
    local col = u32(hov and C.text or C.gold_dim);
    -- refresh icon: the smooth picture at the exact size (whole pixels); the line drawing only if it can't load
    local want = 16 * actions.scale();
    local n = (want <= 17 and 16) or (want <= 21 and 20) or (want <= 25 and 24) or 32;
    local tex = logo_texture('icons/refresh_' .. n .. '.png');
    if tex then
        local px, py = math.floor(ix - n / 2 + 0.5), math.floor(iy - n / 2 + 0.5);
        local ok = pcall(function() dl:AddImage(tex.ptr, { px, py }, { px + n, py + n }, { 0, 0 }, { 1, 1 }, col); end);
        if not ok then dl:AddImage(tex.ptr, { px, py }, { px + n, py + n }); end
    else
        local r, steps, a0, a1 = 5.5, 14, 0.6, 0.6 + 5.2;
        local lxp, lyp = ix + math.cos(a0) * r, iy + math.sin(a0) * r;
        for k = 1, steps do
            local a = a0 + (a1 - a0) * k / steps;
            local qx, qy = ix + math.cos(a) * r, iy + math.sin(a) * r;
            dl:AddLine({ lxp, lyp }, { qx, qy }, col, 1.6);
            lxp, lyp = qx, qy;
        end
    end
    dl:AddText({ ix + 7 + 8, y + (h - lh) / 2 }, u32(hov and C.text or { 0.85, 0.87, 0.93, 1 }), label);
    return clicked;
end

-- Header icons (minimise / close): no box, a thin line or cross that brightens on hover (the cross turns red)
function actions.header_icon(id, kind)
    local x, y = imgui.GetCursorScreenPos();
    local sz = 28;
    local clicked = imgui.InvisibleButton(id, { sz, sz });
    local hov, held = imgui.IsItemHovered(), imgui.IsItemActive();
    local dl = imgui.GetWindowDrawList();
    local red = kind == 'close';
    if hov then
        local bg = red and { 1.0, 0.35, 0.35, held and 0.28 or 0.16 } or { 1, 1, 1, held and 0.10 or 0.06 };
        dl:AddRectFilled({ x, y }, { x + sz, y + sz }, u32(bg), 6);
    end
    local col = hov and (red and { 1.0, 0.55, 0.55, 1 } or C.text) or C.muted;
    local cx, cy, k = x + sz / 2, y + sz / 2, 5.5;
    if kind == 'min' then
        dl:AddLine({ cx - k, cy + 3 }, { cx + k, cy + 3 }, u32(col), 1.6);
    else
        dl:AddLine({ cx - k, cy - k }, { cx + k, cy + k }, u32(col), 1.6);
        dl:AddLine({ cx - k, cy + k }, { cx + k, cy - k }, u32(col), 1.6);
    end
    return clicked;
end

-- The people YunaGearOpt thanks (header middle, "Special thanks")
actions.THANKS = { 'Vekien', 'Tai', 'Ramtough', 'Irondestruction', 'Happyfists' };

-- "Special thanks" (header, right side, ends at right_x): a twinkling star and quiet text; brighter + underline on
-- hover; a click opens the thank-you card
function actions.draw_thanks(right_x)
    local label = 'Special thanks';
    local tw, lh = text_w(label), imgui.GetTextLineHeight();
    local bw = tw + 22;
    imgui.SetCursorPos({ right_x - bw, 56 - lh / 2 });
    local x, y = imgui.GetCursorScreenPos();
    if imgui.InvisibleButton('##ygo_thanks', { bw, lh }) then imgui.OpenPopup('ygo_thanks_card'); end
    local hov = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    local t = actions.fx_time();
    local tw_a = 0.55 + 0.45 * actions.fx_twinkle(t, 1.3, 0.4);
    actions.fx_star(dl, x + 7, y + lh / 2, hov and 6 or 4 + 1.5 * tw_a, hov and 1 or tw_a);
    local col = hov and C.text or C.gold_dim;
    dl:AddText({ x + 20, y }, u32(col), label);
    if hov then dl:AddLine({ x + 20, y + lh + 1 }, { x + 20 + tw, y + lh + 1 }, u32({ C.gold[1], C.gold[2], C.gold[3], 0.9 }), 1.5); end
    if imgui.BeginPopup('ygo_thanks_card') then
        imgui.SetWindowFontScale(1.15);
        imgui.TextColored(C.gold, 'Special thanks');
        imgui.SetWindowFontScale(1.0);
        imgui.Separator();
        imgui.Spacing();
        if imgui.BeginTable('ygo_thanks_t', 2, ImGuiTableFlags_SizingStretchSame) then   -- two columns of names
            for _, n in ipairs(actions.THANKS) do
                imgui.TableNextColumn();
                imgui.TextColored(TIER_ORANGE, '  ' .. n);
            end
            imgui.EndTable();
        end
        imgui.Spacing();
        imgui.TextColored(C.muted, 'Thank you for your support!');
        imgui.EndPopup();
    end
end

-- How far the VanaCore picture is floating right now (pixels, up and down)
function actions.fx_float()
    return math.sin(actions.fx_time() * 1.6) * 2;
end

local function draw_header()
    imgui.PushStyleColor(ImGuiCol_ChildBg, { 0, 0, 0, 0 });
    if imgui.BeginChild('ygo_header', { 0, actions.sc(124) }, false, bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse)) then
        local dl = imgui.GetWindowDrawList();
        local x, y = imgui.GetWindowPos();
        local w, h = imgui.GetWindowSize();
        -- Flat: no fill or glow, one hairline under the header
        gold_line(dl, x, y + h - 1, x + w);

        -- Left: the YGO logo, YUNA GEAROPT and, under the title, who and what was scanned
        local lx = 4;
        local yg = logo_texture('logo.png') or logo_texture('ygo.png');
        if yg then
            local YS = actions.sc(122);
            imgui.SetCursorPos({ 0, 2 });
            local gx, gy = imgui.GetCursorScreenPos();
            -- (no glow circle behind the logo)
            imgui.Image(yg.ptr, { YS, YS });
            pcall(actions.fx_blood, dl, gx, gy, YS, YS);              -- on top of the blade
            local was = ui.ygo_hov;
            ui.ygo_hov = imgui.IsItemHovered();
            if ui.ygo_hov then imgui.SetTooltip('YunaGearOpt ' .. tostring(addon.version)); end
            -- moving the mouse onto the samurai: he slashes (at most once a second)
            local now = actions.fx_time();
            if ui.ygo_hov and not was and now - (ui.slash_last or -9) > 1.0 then ui.slash_t, ui.slash_last = now, now; end
            pcall(actions.fx_ygo_front, dl, gx, gy, YS, YS, ui.ygo_hov);
            pcall(actions.fx_slash, dl, gx, gy, YS, YS);
            lx = YS + 8;
        end
        imgui.SetCursorPos({ lx, actions.sc(26) });
        if not pcall(actions.fx_title, dl) then
            imgui.SetWindowFontScale(1.0);
            imgui.SetCursorPos({ lx, actions.sc(26) });
            title_text('YUNA', 1.5, C.text);
            imgui.SameLine(0, 5);
            title_text('GEAROPT', 1.5, C.gold);
        end
        imgui.SetWindowFontScale(0.95);
        imgui.SetCursorPos({ lx + 1, actions.sc(62) });
        imgui.TextColored(C.text, player_name());
        imgui.SameLine(0, 10);
        if bis.done and actions.big() then
            imgui.TextColored(C.muted, string.format('%d pieces', #owned));
        elseif bis.done then
            imgui.TextColored(C.muted, string.format('%d pieces  |  %d augmented  |  scanned %s', #owned, ui.augmented, ui.last_scan));
        else
            imgui.TextColored(C.gold_dim, string.format('building BiS list %d%%', math.floor(bis.next_id / BIS_LAST_ID * 100)));
        end
        imgui.SetWindowFontScale(1.0);

        if actions.big() then
            -- Big screen layout: SUPPORT on the right, LOCKSTYLE centred between the title and it (no Special thanks)
            local rx = imgui.GetWindowWidth() - 70 - 16;
            local oks, sx = pcall(actions.draw_support, rx);
            if oks and sx then rx = sx - 16; end
            imgui.SetWindowFontScale(0.95);
            local left = lx + math.max(text_w('YUNA GEAROPT') * 1.55, text_w(player_name()) + 10 + text_w(string.format('%d pieces', #owned))) + 20;
            imgui.SetWindowFontScale(1.0);
            pcall(actions.draw_header_pills, w, left, rx);
        else
            -- Middle: LOCKSTYLE and LEVELING, centred together
            pcall(actions.draw_header_pills, w);

            -- Right (from the edge): _ and X, SUPPORT (only with data.support_url), then "Special thanks"
            local rx = imgui.GetWindowWidth() - 70 - 16;
            local oks, sx = pcall(actions.draw_support, rx);
            if oks and sx then rx = sx - 16; end
            pcall(actions.draw_thanks, rx);
        end

        local wwidth = imgui.GetWindowWidth();
        imgui.SetCursorPos({ wwidth - 70, 42 });
        if actions.header_icon('##ygo_compact', 'min') then actions.minimise(); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Minimise (click the logo to reopen)'); end
        imgui.SameLine(0, 6);
        if actions.header_icon('##ygo_close', 'close') then ui.open[1] = false; end

        -- The version running, top right (so everyone can tell which one they have)
        imgui.SetWindowFontScale(1.0);
        local vtext = 'v' .. tostring(addon.version);
        imgui.SetCursorPos({ wwidth - text_w(vtext) - 22, 8 });
        imgui.TextColored({ C.muted[1], C.muted[2], C.muted[3], 0.85 }, vtext);
        if imgui.IsItemHovered() then imgui.SetTooltip('YunaGearOpt ' .. vtext); end
        imgui.SetWindowFontScale(1.0);
    end
    imgui.EndChild();
    imgui.PopStyleColor();
end

local function draw_sidebar()
    imgui.PushStyleColor(ImGuiCol_ChildBg, C.side);
    imgui.PushStyleVar(ImGuiStyleVar_ChildBorderSize, 0);
    -- The sidebar frame doesn't scroll: Rescan, the jobs and the title stay put; the sets scroll in 'ygo_side_sets'
    if imgui.BeginChild('ygo_side', { actions.sc(236), -(actions.sc(54) + (ui.footer_extra or 0)) }, true, bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse)) then
        pcall(actions.glass_edge);
        if actions.rescan_button(imgui.GetWindowWidth() - 28, actions.sc(30)) then
            msg(string.format('Scanned %d pieces (%d augmented).', scan(), ui.augmented));
        end
        if imgui.IsItemHovered() then imgui.SetTooltip('Read your bags again (after you get or move gear)'); end
        caption('JOB');
        -- Job buttons, 4 per row: text in the GEAROPT colours; hover = name and level
        local jf = actions.push_kind('b');
        imgui.SetWindowFontScale(jf and 0.90 or 1.0);
        for i, abbr in ipairs(JOBS) do
            if actions.job_text(i, abbr, actions.sc(47), actions.sc(24)) then select_job(i); end
            if imgui.IsItemHovered() then
                imgui.SetTooltip(string.format('%s  (%s)\nLv.%d   %s', actions.JOB_NAMES[abbr] or abbr, abbr, job_level(i), ROLE[abbr] or ''));
            end
            if i % 4 ~= 0 then imgui.SameLine(0, 4); end
        end
        imgui.SetWindowFontScale(1.0);
        if jf then imgui.PopFont(); end

        imgui.Spacing();
        -- (Lockstyle isn't a gear set: its button is in the header, next to the scan info)
        caption(string.format('%s SETS  (%d)', JOBS[ui.job], #ui.sets - 2));
        -- Section names fold (click), right-click folds / opens them all
        ui.cat_folded = ui.cat_folded or {};
        if ui.cat_folded.Subjob == nil then ui.cat_folded.Subjob = true; end   -- (subjob sets: folded until you open it)
        -- only the sets scroll, in their own area under the fixed part
        imgui.PushStyleColor(ImGuiCol_ChildBg, { 0, 0, 0, 0 });
        local sets_open = imgui.BeginChild('ygo_side_sets', { 0, 0 }, false);
        for _, cat in ipairs(sets_open and CATEGORY_ORDER or {}) do
            local first = true;
            local last_skill = nil;
            for i, d in ipairs(ui.sets) do
                if category(d) == cat then
                    local function header(text)                -- VanaCore's small grey section label; click = fold
                        imgui.Spacing();
                        imgui.SetWindowFontScale(0.86);
                        actions.fold_header(cat, text, C.muted, cat);
                        imgui.SetWindowFontScale(1.0);
                    end
                    if cat == 'Weaponskills' and d.ws and d.ws.skill and d.ws.skill ~= last_skill then
                        if first then header(cat:upper()); first = false; end
                        last_skill = d.ws.skill;
                        imgui.SetWindowFontScale(0.86);
                        if not ui.cat_folded[cat] then
                            local cnt = 0;                               -- how many sets this weapon group holds
                            for _, d2 in ipairs(ui.sets) do
                                if d2.kind == 'ws' and d2.id ~= 'WS' and d2.ws and d2.ws.skill == d.ws.skill then cnt = cnt + 1; end
                            end
                            actions.fold_header('ws:' .. d.ws.skill, '  ' .. (SKILL_NAMES[d.ws.skill] or '') .. '  (' .. cnt .. ')', C.gold_dim);
                        end
                        imgui.SetWindowFontScale(1.0);
                    end
                    if first then
                        header(cat:upper());
                        first = false;
                    end
                    local wsfold = cat == 'Weaponskills' and d.ws and d.ws.skill and ui.cat_folded['ws:' .. d.ws.skill];
                    if not ui.cat_folded[cat] and not wsfold then  -- a folded section shows only its name
                    local label = (d.kind == 'ws' and d.ws and d.id ~= 'WS') and d.ws.name or d.label:gsub('^WS %- ', '');
                    local sel = i == ui.set_idx;
                    local sx, sy = imgui.GetCursorScreenPos();
                    -- A VanaCore row: 24 px tall, white text; the selected one a navy pill with a thin blue bar
                    local ww = imgui.GetWindowWidth();
                    local rw, rh = (ww - 18 - math.floor(actions.sc(26))) - imgui.GetCursorPosX() - 4, actions.sc(26);   -- (up to the switch)
                    if imgui.InvisibleButton('##set' .. i, { rw, rh }) then ui.set_idx, ui.dirty = i, true; end
                    local rhov = imgui.IsItemHovered();
                    local rdl = imgui.GetWindowDrawList();
                    -- the switch's size and place (scaled with the window), and the pill ends just past it at any scale
                    local swW, swH = math.floor(actions.sc(26)), math.floor(actions.sc(14));
                    local swX = ww - 18 - swW;                   -- (window x of the switch)
                    local wx0 = imgui.GetWindowPos();
                    if type(wx0) == 'table' then wx0 = wx0.x or wx0[1]; end
                    local pr = wx0 + swX + swW + math.floor(actions.sc(6));   -- (the pill's right end)
                    if sel then
                        actions.neon_corner(rdl, sx, sy, pr - sx, rh);   -- the panel's gold pill, like the jobs and buttons
                    elseif rhov then
                        rdl:AddRectFilled({ sx, sy }, { pr, sy + rh }, u32({ 1, 1, 1, 0.035 }), rh / 2);
                    end
                    local sbf = actions.push_kind('sb');          -- set names in Segoe UI Semibold
                    local tx_end = sx + rw - 10;                 -- text stops 10 px before the switch
                    rdl:PushClipRect({ sx, sy }, { tx_end, sy + rh }, true);
                    local tcol = d.disabled and { C.muted[1], C.muted[2], C.muted[3], 0.55 } or (sel and { 1, 1, 1, 1 } or { 0.95, 0.95, 0.98, 1 });
                    rdl:AddText({ sx + 14, sy + (rh - imgui.GetTextLineHeight()) / 2 }, u32(tcol), label);
                    rdl:PopClipRect();
                    if text_w(label) + 14 > rw - 10 then              -- a long name fades out instead of ending in a hard cut
                        local bg = C.side;
                        local clear, solid = u32({ bg[1], bg[2], bg[3], 0 }), u32({ bg[1], bg[2], bg[3], 1 });
                        rdl:AddRectFilledMultiColor({ tx_end - 22, sy + 1 }, { tx_end, sy + rh - 1 }, clear, solid, solid, clear);
                    end
                    if rhov and text_w(label) + 14 > rw then imgui.SetTooltip(label); end   -- a name cut off at the edge
                    if sbf then imgui.PopFont(); end
                    -- On / off switch at the end of the row: off = left out of every export (still listed, greyed)
                    if not d.crafting then                          -- (the Crafting set is never exported: no switch)
                    imgui.SameLine(swX);
                    imgui.SetCursorPosY(imgui.GetCursorPosY() + math.floor((rh - swH) / 2));
                    if actions.switch('##seton' .. i, not d.disabled, swW, swH, true) then
                        if d.disabled then
                            actions.add_set(JOBS[ui.job], d.id);
                            msg(string.format('%s: %s is on again (it is exported).', JOBS[ui.job], d.label));
                        else
                            actions.remove_set(JOBS[ui.job], d.id);
                            msg(string.format('%s: %s is off (left out of your XML / LuAshitacast / GearSwap files).', JOBS[ui.job], d.label));
                        end
                        ui.dirty = true;
                    end
                    if imgui.IsItemHovered() then
                        imgui.SetTooltip(d.disabled and 'Off: left out of your exported files. Click to turn it on.'
                            or 'On: this set is exported. Click to leave it out of your files.');
                    end
                    end
                    end                                             -- folded category
                end
            end
        end
        imgui.Dummy({ 1, actions.sc(14) });                   -- (room under the last row: it never sits cut at the edge)
        imgui.EndChild();                                     -- end of the scrolling sets
        imgui.PopStyleColor();
    end
    imgui.EndChild();
    imgui.PopStyleVar();
    imgui.PopStyleColor();
end

function actions.draw_add_set()
    if not imgui.BeginPopup('ygo_addset') then return; end
    local abbr = JOBS[ui.job];
    imgui.TextColored(C.gold, 'Put back a removed ' .. abbr .. ' set');
    imgui.Separator();
    for _, id in ipairs(s.set_removed[abbr] or {}) do
        local def = data.sets[id];
        local label = (def and def.label) or (id:gsub('^ws:', 'WS - '));
        if imgui.Selectable(label .. '##rm_' .. id) then
            actions.add_set(abbr, id);
            ui.dirty = true;
            msg(string.format('%s: the %s set is back. Re-export to get it in your XML / LuAshitacast / GearSwap file.', abbr, label));
            imgui.CloseCurrentPopup();
        end
    end
    imgui.EndPopup();
end


local function draw_picker(def)
    if not imgui.BeginPopup('pick_' .. def.key) then return; end
    imgui.SetWindowFontScale(0.85);
    local pins = ui.pins[ui.ctx] or {};
    imgui.TextColored(C.gold, def.label:upper());
    imgui.SameLine();
    imgui.TextColored(C.muted, '  choose a piece');
    imgui.Separator();
    -- Search box: type part of a name to filter the list (cleared every time the menu opens)
    ui.search = ui.search or { '' };
    imgui.TextColored(C.gold_dim, 'Search');
    imgui.SameLine();
    imgui.PushItemWidth(-1);
    if imgui.IsWindowAppearing() then ui.search[1] = ''; imgui.SetKeyboardFocusHere(); end
    imgui.InputText('##pick_search_' .. def.key, ui.search, 64);
    imgui.PopItemWidth();
    local filter = (ui.search[1] or ''):lower();
    imgui.Separator();
    if imgui.Selectable('Auto  (let the optimizer choose)', pins[def.key] == nil) then set_pin(def.key, nil); imgui.CloseCurrentPopup(); end
    if imgui.Selectable('Leave empty  (no swap)', pins[def.key] == false) then set_pin(def.key, false); imgui.CloseCurrentPopup(); end
    imgui.Separator();
    local bp = ui.bis and ui.bis.assign and ui.bis.assign[def.key];
    if bp then
        local have = owns(bp.item.name);
        imgui.TextColored(C.muted, 'Best in Slot:');
        imgui.SameLine(0, 6);
        imgui.TextColored(TIER_ORANGE, bp.item.name);
        imgui.SameLine(0, 8);
        imgui.TextColored(have and C.green or C.muted, have and '(owned)' or '(not owned)');
        imgui.Separator();
    end
    local list = ui.full[def.key];
    if list == nil then                       -- a "not swapped" weapon slot: every weapon you own that fits it
        list = {};
        local lvl = job_level(ui.job);
        for idx, it in ipairs(owned) do
            if bit.band(it.slots, def.mask) ~= 0 and can_wear(it, ui.job, lvl, false) then
                table.insert(list, { idx = idx, item = it, score = 0 });
            end
        end
        table.sort(list, function(a, b) return a.item.name < b.item.name; end);
    end
    if filter ~= '' then
        local shown = {};
        for _, c in ipairs(list) do
            if c.item.name:lower():find(filter, 1, true) then table.insert(shown, c); end
        end
        list = shown;
    end
    local heads = {};
    if def.key == 'main' or def.key == 'sub' or def.key == 'range' then   -- weapons: grouped by type, best group first
        local order, groups = {}, {};
        for _, c in ipairs(list) do
            local it = c.item;
            local g = SKILL_NAMES[it.skill or 0] or ((it.skill == 48) and 'Fishing' or nil)
                or (((it.shield or 0) > 0) and 'Shield') or ((def.key == 'sub') and 'Grip / other') or 'Other';
            if not groups[g] then groups[g] = {}; table.insert(order, g); end
            table.insert(groups[g], c);
        end
        if #order > 1 then
            local out = {};
            for _, g in ipairs(order) do
                heads[#out + 1] = g .. '  (' .. #groups[g] .. ')';
                for _, c in ipairs(groups[g]) do out[#out + 1] = c; end
            end
            list = out;
        end
    end
    if #list == 0 then
        imgui.TextColored(C.muted, filter ~= '' and 'No piece matches your search.' or 'No wearable piece for this slot.');
    else
        local nh = 0;
        for _ in pairs(heads) do nh = nh + 1; end
        local h = math.min((#list + nh) * actions.sc(26) + 8, actions.sc(340));
        if imgui.BeginChild('pick_list_' .. def.key, { actions.sc(470), h }, false) then
            imgui.SetWindowFontScale(1.05);
            local current = ui.result and ui.result[def.key];
            for i, c in ipairs(list) do
                if heads[i] then imgui.TextColored(C.gold_dim, heads[i]); end
                local bis_piece = ui.bis and ui.bis.assign and ui.bis.assign[def.key];
                local is_bis = bis_piece ~= nil and c.score > 0 and name_key(bis_piece.item.name) == name_key(c.item.name);
                local label = string.format('%-26s   %s%s##p%d', c.item.name, c.item.where,
                    c.item.augmented and '   AUG' or '', i);
                local rc = c.score > 0 and tier(slot_ratio(def.key, c.score)) or C.muted;
                imgui.PushStyleColor(ImGuiCol_Text, rc);
                local picked = imgui.Selectable(label, current ~= nil and current.idx == c.idx);
                imgui.PopStyleColor();
                if is_bis then
                    imgui.SameLine(imgui.GetWindowWidth() - 46);
                    imgui.TextColored(TIER_ORANGE, 'BiS');
                end
                if picked then
                    set_pin(def.key, { name = c.item.name, where = c.item.where });
                    imgui.CloseCurrentPopup();
                end
                if imgui.IsItemHovered() then item_tooltip(c.item); end
            end
        end
        imgui.EndChild();
    end
    imgui.EndPopup();
end




-- A small rounded tag (bag, PREF, AUG, PIN) on the card's second line
function actions.tag(text, col, first)
    if not first then imgui.SameLine(0, 4); end
    imgui.SetWindowFontScale(0.78);
    local w, h = text_w(text) + (first and 0 or 4), imgui.GetTextLineHeight() + 2;
    local x, y = imgui.GetCursorScreenPos();
    local dl = imgui.GetWindowDrawList();
    dl:AddText({ x + (first and 0 or 4), y + 1 }, u32({ col[1], col[2], col[3], 0.85 }), text);   -- (plain words, no box)
    imgui.Dummy({ w, h });
    imgui.SetWindowFontScale(0.95);
end

-- Clip to the whole card, but never outside the visible content area (Window scale 140-150%: cards scroll)
function actions.push_card_clip(dl, x, y, w, h)
    local x0, y0, x1, y1 = x, y, x + w, y + h;
    local cc = ui.content_clip;
    if cc then
        x0, y0, x1, y1 = math.max(x0, cc[1]), math.max(y0, cc[2]), math.min(x1, cc[3]), math.min(y1, cc[4]);
        if x1 < x0 then x1 = x0; end
        if y1 < y0 then y1 = y0; end
    end
    dl:PushClipRect({ x0, y0 }, { x1, y1 }, false);
end






-- The job's dual-wield pair, used instead of a set's weapons while subbing NIN or DNC.
-- Picked once per job (saved like other picks, key 'JOB|DWPAIR').
function actions.dw_pair(abbr)
    if (data.no_dwpair or {})[abbr] then return nil; end          -- BLU: /dw locks its weapons instead
    local p = ui.pins[abbr .. '|DWPAIR'];
    if type(p) ~= 'table' then return nil; end
    local pair = {};
    for _, k in ipairs({ 'main', 'sub' }) do
        if type(p[k]) == 'table' and p[k].name then pair[k] = p[k].name; end
    end
    return next(pair) and pair or nil;
end

function actions.draw_dw_pair()
    local d = ui.desc;
    if d == nil or not d.dwpair then return; end                  -- only on the "/NIN /DNC Weapons" entry
    local abbr, key = JOBS[ui.job], JOBS[ui.job] .. '|DWPAIR';
    local pair = ui.pins[key] or {};
    imgui.TextColored(C.muted, '/NIN and /DNC weapons');
    if imgui.IsItemHovered() then
        imgui.SetTooltip('These weapons are locked if your sub is /NIN or /DNC to prevent TP Loss.');
    end
    for _, slot in ipairs({ { k = 'main', label = 'DW MAIN', mask = 0x0001 }, { k = 'sub', label = 'DW SUB', mask = 0x0002 } }) do
        imgui.SameLine(0, 12);
        local cur = type(pair[slot.k]) == 'table' and pair[slot.k].name or nil;
        imgui.TextColored(C.gold_dim, slot.label);
        imgui.SameLine(0, 6);
        if imgui.Button((cur or '(none)') .. '##dwp_' .. slot.k, { 190, 24 }) then
            ui.dw_search = { '' };
            imgui.OpenPopup('dwpick_' .. slot.k);
        end
        if imgui.BeginPopup('dwpick_' .. slot.k) then
            imgui.SetWindowFontScale(1.05);
            imgui.TextColored(C.gold, slot.label .. '  (/NIN and /DNC)');
            imgui.Separator();
            imgui.TextColored(C.gold_dim, 'Search');
            imgui.SameLine();
            imgui.PushItemWidth(-1);
            if imgui.IsWindowAppearing() then imgui.SetKeyboardFocusHere(); end
            ui.dw_search = ui.dw_search or { '' };
            imgui.InputText('##dwp_search_' .. slot.k, ui.dw_search, 64);
            imgui.PopItemWidth();
            local filter = (ui.dw_search[1] or ''):lower();
            imgui.Separator();
            if imgui.Selectable('None  (leave weapons alone with /NIN or /DNC)', cur == nil) then
                pair[slot.k] = nil; ui.pins[key] = pair; settings.save(); imgui.CloseCurrentPopup();
            end
            imgui.Separator();
            local list, lvl = {}, job_level(ui.job);
            for _, it in ipairs(owned) do
                if bit.band(it.slots, slot.mask) ~= 0 and can_wear(it, ui.job, lvl, false)
                        and (filter == '' or it.name:lower():find(filter, 1, true)) then
                    table.insert(list, it);
                end
            end
            table.sort(list, function(a, b) return a.name < b.name; end);
            if imgui.BeginChild('dwp_list_' .. slot.k, { 420, math.min(#list * 24 + 8, 300) }, false) then
                imgui.SetWindowFontScale(1.05);
                for i, it in ipairs(list) do
                    if imgui.Selectable(string.format('%-26s   %s##dwi%d', it.name, it.where, i), cur == it.name) then
                        pair[slot.k] = { name = it.name, where = it.where };
                        ui.pins[key] = pair; settings.save(); imgui.CloseCurrentPopup();
                    end
                    if imgui.IsItemHovered() then item_tooltip(it); end
                end
            end
            imgui.EndChild();
            imgui.EndPopup();
        end
    end
    imgui.Spacing();
end


local function copy_current_set(fmt)
    if ui.desc == nil then return; end
    local out, assign, name = {}, ui.result or {}, ui.desc.name;
    local covered = covered_slots(assign);
    if fmt == 'lac' then                       -- LuAshitacast: paste inside "local sets = { ... }"
        table.insert(out, string.format('    [%q] = {', name));
        for _, def in ipairs(SLOTS) do
            local c = assign[def.key];
            if covered[def.key] then table.insert(out, string.format("        %s = 'displaced',", LAC_SLOT[def.key]));
            elseif c then table.insert(out, string.format('        %s = %q,', LAC_SLOT[def.key], c.item.name)); end
        end
        table.insert(out, '    },');
    elseif fmt == 'gs' then                    -- GearSwap: paste inside get_sets()
        table.insert(out, string.format('    sets[%q] = {', name));
        for _, def in ipairs(SLOTS) do
            local c = assign[def.key];
            if covered[def.key] then table.insert(out, string.format('        %s = empty,', GS_SLOT[def.key]));
            elseif c then table.insert(out, string.format('        %s = %q,', GS_SLOT[def.key], gs_name(c.item.name))); end
        end
        table.insert(out, '    }');
    else
        set_xml_lines(out, '', name, assign);
    end
    imgui.SetClipboardText(table.concat(out, '\n'));
    local kind = (fmt == 'lac' and 'LuAshitacast') or (fmt == 'gs' and 'GearSwap') or 'XML';
    msg('Set "' .. name .. '" copied to clipboard (' .. kind .. ').');
end

-- Import what you're wearing into the open set: every slot the set uses gets your equipped piece as its pick
-- (an empty slot stays empty). Saved like any other pick, so exports and the lockstyle use it.
function actions.import_equipped()
    if ui.desc == nil or ui.desc.info then return; end
    scan();                                                    -- so pieces you just got are known
    local count = 0;
    local ok, err = pcall(function()
        local inv = AshitaCore:GetMemoryManager():GetInventory();
        local res = AshitaCore:GetResourceManager();
        for _, def in ipairs(active_slots(ui.desc)) do
            local pick = false;
            local e = inv:GetEquippedItem(EQUIP_ID[def.key]);
            local idx = e and bit.band(e.Index, 0x00FF) or 0;
            if idx ~= 0 then
                local cid = bit.rshift(bit.band(e.Index, 0xFF00), 8);
                local it = inv:GetContainerItem(cid, idx);
                local r = (it ~= nil and it.Id ~= 0 and it.Id ~= 65535) and res:GetItemById(it.Id) or nil;
                if r then
                    pick = { name = r.Name[1], where = CONTAINERS[cid] or 'Inventory' };
                    count = count + 1;
                end
            end
            set_pin(def.key, pick, true);
        end
    end);
    settings.save();
    if not ok then msg('Import error: ' .. tostring(err)); return; end
    msg(string.format('Imported %d equipped pieces into %s %s.', count, JOBS[ui.job], ui.desc.label));
    if ui.desc.lockstyle and ui.job == main_job() then look.apply(ui.job, false); end
end

-- /ygo augcheck: every augmented piece you own and what the addon reads from it, so a missing or misread
-- augment can be found and fixed. Chat shows the problems; the full list goes to augment_check.txt.
function actions.augment_report()
    local n = scan();
    local lines, problems, augmented = {}, {}, 0;
    table.insert(lines, string.format('YunaGearOpt %s augment check for %s, %s (%d pieces scanned)', addon.version, player_name(),
        os.date('%Y-%m-%d %H:%M'), n));
    table.insert(lines, 'Each line: item [bag] -> augment stats the addon reads | UNKNOWN = augment ids it does not recognise yet');
    table.insert(lines, '');
    local list = {};
    for _, it in ipairs(owned) do
        if it.augmented or #it.unknown > 0 then table.insert(list, it); end
    end
    table.sort(list, function(a, b) return a.name < b.name; end);
    for _, it in ipairs(list) do
        augmented = augmented + 1;
        local parts = {};
        for k, v in pairs(it.aug or {}) do table.insert(parts, label_of(k) .. ' ' .. fmt_num(v)); end
        table.sort(parts);
        local line = string.format('%s [%s] -> %s', it.name, it.where, #parts > 0 and table.concat(parts, ', ') or '(none read)');
        if #it.unknown > 0 then
            local ids = {};
            for _, id in ipairs(it.unknown) do table.insert(ids, tostring(id)); end
            line = line .. ' | UNKNOWN: ' .. table.concat(ids, ', ');
            table.insert(problems, it.name .. ' (unknown augment ' .. table.concat(ids, ', ') .. ')');
        end
        table.insert(lines, line);
    end
    local path = base_path() .. 'augment_check.txt';
    local ok = write_file(path, table.concat(lines, '\n') .. '\n');
    msg(string.format('Augment check: %d augmented pieces, %d with augments the addon does not recognise.', augmented, #problems));
    for i, p in ipairs(problems) do
        if i > 10 then msg(string.format('  ...and %d more (see the file)', #problems - 10)); break; end
        msg('  ' .. p);
    end
    if ok then msg('  Full list saved to addons\\yunagearopt\\augment_check.txt - send it to Yunas if anything looks wrong.'); end
end

-- "Before you export" window: recommends a backup and lists exactly which files will be replaced
-- IMPORT XML ---------------------------------------------------------------------------------------------------------
-- The job's LegacyAC file: config\LegacyAC\<Name>_<JOB>.xml of the launcher that is running (else the addon's legacyac\ copy)
function actions.xml_path(job)
    local fname = player_name() .. '_' .. JOBS[job] .. '.xml';
    local install = nil;
    pcall(function() install = AshitaCore:GetInstallPath(); end);
    local tries = {};
    if install then table.insert(tries, install:gsub('[\\/]+$', '') .. '\\config\\LegacyAC\\' .. fname); end
    table.insert(tries, base_path() .. 'legacyac\\' .. fname);
    for _, path in ipairs(tries) do
        local f = io.open(path, 'r');
        if f then f:close(); return path, fname; end
    end
    return nil, fname;
end

-- Copy every set of the XML whose name YunaGearOpt uses into your picks (slots the XML set doesn't list are left empty,
-- so the set matches the file). <Set>_Weapons goes into <Set>; DualWieldWeapons into "/NIN /DNC Weapons".
function actions.import_xml(job)
    local path, fname = actions.xml_path(job);
    if path == nil then msg('No ' .. fname .. ' found in config\\LegacyAC (or addons\\yunagearopt\\legacyac).'); return; end
    local f = io.open(path, 'r');
    local text = f and f:read('*a') or '';
    if f then f:close(); end
    local function unesc(v)
        return (v:gsub('&apos;', "'"):gsub('&quot;', '"'):gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&amp;', '&'):gsub('^%s+', ''):gsub('%s+$', ''));
    end
    local tag_key = {};
    for _, def in ipairs(SLOTS) do tag_key[def.tag] = def.key; end
    -- set name (lower case) -> slot -> item name (false = removed / empty)
    local xml_sets, order = {}, {};
    for name, body in text:gmatch('<set%s+name%s*=%s*"([^"]+)"[^>]*>(.-)</set>') do
        name = unesc(name);
        local target = name:gsub('_Weapons$', '');
        if name == 'DualWieldWeapons' then target = 'DWPAIR'; end
        local k = target:lower();
        if xml_sets[k] == nil then xml_sets[k] = {}; table.insert(order, target); end
        for tag, val in body:gmatch('<(%w+)[^>]*>([^<]*)</%1>') do
            local key = tag_key[tag:lower()];
            if key then
                local v = unesc(val);
                if v:lower() == 'remove' or v == '' then xml_sets[k][key] = false;
                elseif v:lower() ~= 'displaced' then xml_sets[k][key] = v; end
            end
        end
    end
    local abbr = JOBS[job];
    local mine = {};
    for _, it in ipairs(owned) do mine[name_key(it.name)] = mine[name_key(it.name)] or it; end
    local done, skipped, missing, used = 0, {}, 0, {};
    for _, desc in ipairs(build_sets(job)) do
        local x = xml_sets[desc.name:lower()];
        if x and not desc.lockstyle and not used[desc.name:lower()] then
            used[desc.name:lower()] = true;
            local picks = {};
            local slots = desc.dwpair and { { key = 'main' }, { key = 'sub' } } or active_slots(desc);
            for _, def in ipairs(slots) do
                local v = x[def.key];
                if v then
                    local it = mine[name_key(v)];
                    picks[def.key] = { name = it and it.name or v, where = it and it.where or nil };
                    if not it then missing = missing + 1; end
                elseif not desc.dwpair then
                    picks[def.key] = false;                  -- not in the XML set: the set leaves it alone too
                end
            end
            ui.pins[abbr .. '|' .. desc.id] = picks;
            done = done + 1;
        end
    end
    for _, n in ipairs(order) do
        if not used[n:lower()] then table.insert(skipped, n); end
    end
    settings.save();
    ui.dirty = true;
    msg(string.format('%s: imported %d set%s from %s.', abbr, done, done == 1 and '' or 's', fname));
    if missing > 0 then
        msg(string.format('  %d piece%s in the file you don\'t own: YunaGearOpt uses your best piece for those slots until you get them.',
            missing, missing == 1 and '' or 's'));
    end
    if #skipped > 0 then msg('  Not imported (YunaGearOpt has no set with that name): ' .. table.concat(skipped, ', ')); end
end

function actions.import_xml_tip()
    local nl = string.char(10);
    return table.concat({
        'IMPORT XML  -  copy your XML file' .. string.char(39) .. 's sets into YunaGearOpt', '',
        'Reads ' .. player_name() .. '_' .. JOBS[ui.job] .. '.xml (config/LegacyAC) and puts each of its sets into the matching',
        'YunaGearOpt set, so this window shows exactly the gear your XML uses.', '',
        'ALT CHARACTERS: if you copied another character' .. string.char(39) .. 's XML and renamed it for this character',
        '(e.g. your main' .. string.char(39) .. 's Main_BLU.xml copied as Alt_BLU.xml), YunaGearOpt doesn' .. string.char(39) .. 't know about that file.',
        'Click this on the alt and the sets here will match what the game is really using.', '',
        '- Sets are matched by name (files made by YunaGearOpt match completely).',
        '- It replaces your picks in those sets; "Reset picks" undoes one set.',
        '- Pieces you don' .. string.char(39) .. 't own: your best piece is used until you get them.',
        'A window asks before anything changes.' }, nl);
end

function actions.draw_import_xml_confirm()
    if not ui.import_xml_open then return; end
    imgui.OpenPopup('ygo_import_xml');
    pcall(actions.center_next);
    if imgui.BeginPopupModal('ygo_import_xml', nil, bit.bor(ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoTitleBar)) then
        local path, fname = actions.xml_path(ui.job);
        title_text('Import ' .. JOBS[ui.job] .. ' sets from your XML', 1.15, C.gold);
        imgui.Spacing();
        imgui.PushTextWrapPos(imgui.GetCursorPosX() + 470);
        imgui.TextColored(C.text, 'This copies the sets from ' .. fname .. ' into YunaGearOpt, so the window shows exactly the gear your XML file uses.');
        imgui.Spacing();
        imgui.TextColored(C.text, 'Made for alt characters: if you copied your main\'s XML for an alt (for example Main_BLU.xml copied as '
            .. 'Alt_BLU.xml), YunaGearOpt doesn\'t know about it. Import it here on the alt and the sets match.');
        imgui.Spacing();
        imgui.TextColored(C.muted, '- Sets are matched by name. Files made by YunaGearOpt match completely; sets with other names are skipped and listed in chat.');
        imgui.TextColored(C.muted, '- It replaces your picks in the matched ' .. JOBS[ui.job] .. ' sets. "Reset picks" puts one set back to automatic.');
        imgui.TextColored(C.muted, '- Pieces you don\'t own: your best piece is used in that slot until you get them.');
        imgui.PopTextWrapPos();
        imgui.Spacing();
        if path then imgui.TextColored(C.green, 'Found: ' .. path); else imgui.TextColored(C.red, 'No ' .. fname .. ' found in config\\LegacyAC.'); end
        imgui.Spacing();
        if path and accent_button('IMPORT##ygo_ixml_go', { 140, 32 }, true) then
            actions.import_xml(ui.job);
            ui.import_xml_open = false;
            imgui.CloseCurrentPopup();
        end
        if path then imgui.SameLine(0, 8); end
        if ghost_button('Cancel##ygo_ixml_no', { 100, 32 }) then
            ui.import_xml_open = false;
            imgui.CloseCurrentPopup();
        end
        imgui.EndPopup();
    end
end

function actions.keep_rect()                                         -- (inside the YGO window: where it is)
    local x, y = imgui.GetWindowPos();
    if type(x) == 'table' then x, y = x.x or x[1], x.y or x[2]; end
    local w, h = imgui.GetWindowSize();
    if type(w) == 'table' then w, h = w.x or w[1], w.y or w[2]; end
    ui.rect = { tonumber(x) or 0, tonumber(y) or 0, tonumber(w) or 0, tonumber(h) or 0 };
end
function actions.center_next()                                       -- (a popup: opens in the middle of the YGO window, on screen)
    local r = ui.rect;
    local cx, cy;
    if r and r[3] > 0 then cx, cy = r[1] + r[3] / 2, r[2] + r[4] / 2; end
    local SW, SH = 1920, 1080;
    pcall(function() local d = imgui.GetIO().DisplaySize; SW, SH = tonumber(d.x) or SW, tonumber(d.y) or SH; end);
    if not cx then cx, cy = SW / 2, SH / 2; end
    cx = math.max(200, math.min(cx, SW - 200));
    cy = math.max(120, math.min(cy, SH - 120));
    imgui.SetNextWindowPos({ cx, cy }, ImGuiCond_Appearing, { 0.5, 0.5 });
end
local function draw_export_confirm()
    local id = 'Before you export###ygo_export';
    if ui.open_export_popup and s.export_ask == false then          -- "Don't ask again": do what you chose last time
        ui.open_export_popup = false;
        local kind = ui.pending_export or 'xml';
        if s.export_backup then backup_targets(kind); end
        EXPORTS[kind].run();
        actions.reload_after_export(kind);
        ui.pending_export = nil;
        return;
    end
    if ui.open_export_popup then
        imgui.OpenPopup(id);
        ui.open_export_popup = false;
        ui.export_noask = { false };
        pcall(actions.center_next);                                  -- (only the frame it opens: never left for another window)
    end
    if not imgui.BeginPopupModal(id, nil, ImGuiWindowFlags_AlwaysAutoResize) then return; end
    local kind = ui.pending_export or 'xml';
    local e = EXPORTS[kind];
    title_text('Recommendation: back up your current files first', 1.1, C.gold);
    imgui.Spacing();
    imgui.Text(string.format('Exporting the %s %s will write these files:', JOBS[ui.job], e.label));
    for _, t in ipairs(export_targets(kind)) do
        local exists = file_exists(t[1] .. t[2]);
        imgui.TextColored(exists and C.red or C.muted, '   ' .. t[3]);
        imgui.SameLine();
        imgui.TextColored(exists and C.red or C.green, exists and '  (already there - will be replaced)' or '  (new file)');
    end
    if kind == 'gs' then
        imgui.TextColored(C.muted, 'Your Windower GearSwap folder is not touched: you copy the file there yourself.');
    end
    imgui.Spacing();
    imgui.TextColored(C.muted, 'BACK UP & EXPORT keeps a copy of each file as NAME_backup_<date> in the same folder.');
    imgui.Spacing();
    local lx, ly = imgui.GetCursorScreenPos();
    gold_line(imgui.GetWindowDrawList(), lx, ly, lx + 420, 0.5);
    imgui.Spacing();
    ui.export_noask = ui.export_noask or { false };
    imgui.Checkbox("Don't ask again (do the same every time)##ygo_noask", ui.export_noask);
    if imgui.IsItemHovered() then
        imgui.SetTooltip('Next exports skip this window and do what you click now (back up or not).\n'
            .. 'Bring the question back from the Export menu: "Ask before exporting again".');
    end
    imgui.Spacing();
    local b1, b2, b3 = 'BACK UP & EXPORT', 'EXPORT WITHOUT BACKUP', 'CANCEL';
    local function finish() ui.pending_export = nil; imgui.CloseCurrentPopup(); end
    local function remember(backup)
        if ui.export_noask[1] then s.export_ask, s.export_backup = false, backup; settings.save(); end
    end
    if accent_button(b1 .. '##ygo_bk', { btn_w(b1), 32 }, true) then remember(true); backup_targets(kind); e.run(); actions.reload_after_export(kind); finish(); end
    imgui.SameLine(0, 8);
    if imgui.Button(b2 .. '##ygo_nobk', { btn_w(b2), 32 }) then remember(false); e.run(); actions.reload_after_export(kind); finish(); end
    imgui.SameLine(0, 8);
    if ghost_button(b3 .. '##ygo_cancel', { btn_w(b3), 32 }) then finish(); end
    imgui.EndPopup();
end

-- A button with a small chevron (the game font has no arrow glyph): opens a menu
function actions.menu_button(label, id, w, accent)
    if accent then
        imgui.PushStyleColor(ImGuiCol_Button, { C.gold[1], C.gold[2], C.gold[3], 0.14 });
        imgui.PushStyleColor(ImGuiCol_ButtonHovered, { C.gold[1], C.gold[2], C.gold[3], 0.24 });
        imgui.PushStyleColor(ImGuiCol_ButtonActive, { C.gold[1], C.gold[2], C.gold[3], 0.32 });
        imgui.PushStyleColor(ImGuiCol_Text, { 1, 1, 1, 1 });
    end
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.Button(label .. '      ##' .. id, { w, 30 });
    if accent then imgui.PopStyleColor(4); end
    local dl, cx, cy = imgui.GetWindowDrawList(), x + w - 16, y + 15;
    local col = u32(accent and { 1, 1, 1, 1 } or C.muted);
    dl:AddLine({ cx - 4, cy - 2 }, { cx, cy + 2 }, col, 1.5);
    dl:AddLine({ cx, cy + 2 }, { cx + 4, cy - 2 }, col, 1.5);
    if clicked then imgui.OpenPopup(id); end
    return clicked;
end


-- The Import menu (Gear I am wearing / XML file) and the Export menu (every set, or only this one to the clipboard)
function actions.import_menu()
    if not imgui.BeginPopup('ygo_import_menu') then return; end
    if imgui.Selectable('Gear I am wearing  (this set)') then actions.import_equipped(); end
    if imgui.IsItemHovered() then
        imgui.SetTooltip('Puts the gear you are wearing right now into this set (' .. (ui.desc and ui.desc.label or '') .. ').\n'
            .. 'Each slot the set uses gets your equipped piece; an empty slot stays empty.\nReset picks undoes it.');
    end
    if imgui.Selectable('XML file  (alt characters)') then ui.import_xml_open = true; end
    if imgui.IsItemHovered() then imgui.SetTooltip(actions.import_xml_tip()); end
    imgui.EndPopup();
end
-- BST jug window: shows while you are BST (/ygo jugs hides / shows it). Pick the jug for Call Beast and for Bestial
-- Loyalty, then SAVE exports your BST file again (the kind you exported last) and reloads it.
function actions.jug_window()
    if s.jug_window == false or s.jug_pick == false then return; end
    local bst = nil;
    for id, a in pairs(JOBS) do if a == 'BST' then bst = id; end end
    if bst == nil or main_job() ~= bst then ui.jw_scanned = nil; return; end
    if not ui.jw_scanned then ui.jw_scanned = true; pcall(scan); end
    imgui.SetNextWindowPos({ 30, 560 }, ImGuiCond_FirstUseEver);
    local open = { true };
    local nc, nv = push_theme();                                     -- (the YunaGearOpt look: dark glass, gold, Segoe UI)
    local fontpushed = actions.push_font();
    imgui.PushStyleColor(ImGuiCol_Border, { C.gold[1], C.gold[2], C.gold[3], 0.35 });
    imgui.PushStyleVar(ImGuiStyleVar_WindowBorderSize, 1);
    local ok_draw = pcall(function()
        if imgui.Begin('BST jugs##ygo_jugs', open, bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse,
                ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoScrollbar)) then
            title_text('BST', 1.0, C.text);
            imgui.SameLine(0, 4);
            title_text('JUGS', 1.0, C.gold);
            imgui.SameLine(330);
            if actions.header_icon('##jw_close', 'close') then open[1] = false; end
            local lx, ly = imgui.GetCursorScreenPos();
            gold_line(imgui.GetWindowDrawList(), lx, ly, lx + 352, 0.5);
            imgui.Dummy({ 1, 6 });
            do
                for _, w in ipairs({ { 'cb', 'Call Beast' }, { 'bl', 'Bestial Loyalty' } }) do
                    imgui.AlignTextToFramePadding();
                    imgui.TextColored(C.gold, w[2]);
                    imgui.SameLine(140);
                    actions.jug_combo('##jw_' .. w[1], w[1], bst, 212);
                end
                imgui.Dummy({ 1, 4 });
                local kind = s.last_export or 'xml';
                if accent_button('SAVE##jw_save', { 352, 30 }, true) then
                    local keep = ui.job;
                    ui.job = bst;
                    local ok, err = pcall(function() scan(); EXPORTS[kind].run(); actions.reload_after_export(kind); end);
                    ui.job = keep;
                    ui.dirty = true;
                    if not ok then msg('Could not save the jugs: ' .. tostring(err)); end
                end
                if imgui.IsItemHovered() then
                    imgui.SetTooltip('Exports your BST ' .. EXPORTS[kind].label .. ' again with these jugs and reloads it.');
                end
            end
        end
        imgui.End();
    end);
    imgui.PopStyleVar(1);
    imgui.PopStyleColor(1);
    if fontpushed then imgui.PopFont(); end
    imgui.PopStyleVar(nv);
    imgui.PopStyleColor(nc);
    if not ok_draw then return; end
    if not open[1] then s.jug_window = false; pcall(settings.save); msg('BST jug window hidden. /ygo jugs shows it again.'); end
end
function actions.export_menu()
    if not imgui.BeginPopup('ygo_export_menu') then return; end
    imgui.TextColored(C.muted, 'Export every ' .. JOBS[ui.job] .. ' set + rules');
    imgui.Separator();
    if imgui.Selectable('XML  (LegacyAC)') then ask_export('xml'); end
    if imgui.IsItemHovered() then imgui.SetTooltip('-> config\\LegacyAC\\Name_' .. JOBS[ui.job] .. '.xml'); end
    if imgui.Selectable('LuAshitacast') then ask_export('lac'); end
    if imgui.IsItemHovered() then imgui.SetTooltip('-> config\\addons\\luashitacast\\Name_ID\\' .. JOBS[ui.job] .. '.lua\n(an existing profile is backed up first)'); end
    if imgui.Selectable('GearSwap  (Windower)') then ask_export('gs'); end
    if imgui.IsItemHovered() then imgui.SetTooltip('-> copy to Windower\\addons\\GearSwap\\data\\Name_' .. JOBS[ui.job] .. '.lua'); end
    if s.export_ask == false then                                    -- (the backup question was switched off)
        if imgui.Selectable('Ask before exporting again') then s.export_ask = nil; settings.save(); end
        if imgui.IsItemHovered() then
            imgui.SetTooltip('Exports now ' .. (s.export_backup and 'back up your files first' or 'skip the backup')
                .. ' without asking.\nClick to get the "Before you export" window back.');
        end
    end
    local d = ui.desc;
    if d and not d.info and not d.dwpair then
        imgui.Spacing();
        imgui.TextColored(C.muted, 'Copy only this set (' .. d.label .. ')');
        imgui.Separator();
        if imgui.Selectable('XML  (copy set)') then copy_current_set('xml'); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Copies just this <set> to the clipboard.\nNo file is written: paste it into your own XML.'); end
        if imgui.Selectable('LuAshitacast  (copy set)') then copy_current_set('lac'); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Copies just this set to the clipboard.\nNo file is written: paste it inside your profile\'s sets table.'); end
        if imgui.Selectable('GearSwap  (copy set)') then copy_current_set('gs'); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Copies just this set to the clipboard.\nNo file is written: paste it inside get_sets().'); end
    end
    imgui.EndPopup();
end

----------------------------------------------------------------------------------------------------
-- UI: the Calm sheet (s.calm, on unless /ygo layout classic): a top bar (job, set-type tabs, settings), the tab's sets
-- on the left, the set as plain lists (Armor | Accessories, Weapons), everything else on hover or behind the gear icon
----------------------------------------------------------------------------------------------------
actions.CALM_TABS = { { 'Melee', 'Melee' }, { 'Weaponskills', 'Weaponskills' }, { 'Defense & Idle', 'Idle and defence' },
    { 'Precast', 'Precast' }, { 'Magic', 'Magic' }, { 'Abilities', 'Abilities' }, { 'Lockstyle', 'Look' } };
actions.CALM_ARMOR = { 'head', 'body', 'hands', 'back', 'waist', 'legs', 'feet' };
actions.CALM_ACC = { 'neck', 'ear1', 'ear2', 'ring1', 'ring2' };
actions.CALM_WEAP = { 'main', 'sub', 'range', 'ammo' };
actions.CALM_SOFT = { 1, 1, 1, 0.45 };                               -- (quiet labels: slot names, group names)

function actions.avail_w()
    local w = imgui.GetContentRegionAvail();
    if type(w) == 'table' then w = w.x or w[1]; end
    return tonumber(w) or 400;
end

-- A pill: a tab, a quiet button (glass) or the main one (gold glass). o = { sel, quiet, arrow, w }. Returns clicked.
function actions.calm_pill(id, label, o)
    o = o or {};
    local tw, h = text_w(label), actions.sc(28);
    local aw = o.arrow and actions.sc(16) or 0;
    local w = o.w or (tw + actions.sc(26) + aw);
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton(id, { w, h });
    local hov, held = imgui.IsItemHovered(), imgui.IsItemActive();
    local dl = imgui.GetWindowDrawList();
    if o.solid then
        local c = o.solid;
        dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ c[1], c[2], c[3], held and 0.75 or (hov and 1 or 0.90) }), h / 2);
    elseif o.sel then
        actions.neon_corner(dl, x, y, w, h);
    elseif o.quiet then
        dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, held and 0.13 or (hov and 0.09 or 0.05) }), h / 2);
    elseif hov then
        dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, 0.06 }), h / 2);
    end
    local tc = o.solid and { 0.10, 0.06, 0.03, 1 } or ((o.sel or hov) and { 1, 1, 1, 1 } or (o.quiet and { 1, 1, 1, 0.82 } or C.muted));
    local tx = x + (w - aw - tw) / 2;
    dl:AddText({ tx, y + (h - imgui.GetTextLineHeight()) / 2 }, u32(tc), label);
    if o.arrow then
        local cx, cy = x + w - actions.sc(15), y + h / 2 + 1;
        dl:AddLine({ cx - 4, cy - 2 }, { cx, cy + 2 }, u32(tc), 1.5);
        dl:AddLine({ cx, cy + 2 }, { cx + 4, cy - 2 }, u32(tc), 1.5);
    end
    return clicked;
end
function actions.calm_pill_w(label, arrow) return text_w(label) + actions.sc(26) + (arrow and actions.sc(16) or 0); end

-- The gear icon (top right): a ring with eight teeth
function actions.calm_gear(id)
    local x, y = imgui.GetCursorScreenPos();
    local sz = 28;
    local clicked = imgui.InvisibleButton(id, { sz, sz });
    local hov = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    if hov then dl:AddRectFilled({ x, y }, { x + sz, y + sz }, u32({ 1, 1, 1, 0.06 }), 6); end
    local col = u32(hov and C.text or C.gold_dim);
    local cx, cy = x + sz / 2, y + sz / 2;
    -- the gear picture (images/icons/settings_N.png, white, tinted here) at a whole-pixel size; lines only if it can't load
    local want = 20 * actions.scale();
    local n = (want <= 17 and 16) or (want <= 22 and 20) or 24;   -- (the button is 28 px)
    local tex = logo_texture('icons/settings_' .. n .. '.png');
    if tex then
        local px, py = math.floor(cx - n / 2 + 0.5), math.floor(cy - n / 2 + 0.5);
        if not pcall(function() dl:AddImage(tex.ptr, { px, py }, { px + n, py + n }, { 0, 0 }, { 1, 1 }, col); end) then
            dl:AddImage(tex.ptr, { px, py }, { px + n, py + n });
        end
        return clicked;
    end
    dl:AddCircle({ cx, cy }, 5, col, 20, 1.7);
    for k = 0, 7 do
        local a = k * math.pi / 4;
        dl:AddLine({ cx + math.cos(a) * 6.5, cy + math.sin(a) * 6.5 }, { cx + math.cos(a) * 9, cy + math.sin(a) * 9 }, col, 2.4);
    end
    return clicked;
end

-- One switch row in the settings menu
function actions.calm_switch_row(id, label, on, tip)
    local _, y = imgui.GetCursorPos();
    local clicked = actions.switch(id, on);
    if imgui.IsItemHovered() and tip then imgui.SetTooltip(tip); end
    imgui.SameLine(0, 10);
    imgui.SetCursorPosY(y + (20 - imgui.GetTextLineHeight()) / 2);
    imgui.TextColored(on and C.text or C.muted, label);
    if imgui.IsItemHovered() and tip then imgui.SetTooltip(tip); end
    imgui.SetCursorPosY(y + 28);
    return clicked;
end

-- The gear icon's menu: the job's settings, Window scale, thanks / support / layout
-- The job's options in one quiet row under the set card: small switches (the name is clickable too), Macros on the right
function actions.craft_opts()                                       -- Crafting set: which craft (Auto + the 9)
    local x0 = imgui.GetCursorPosX();
    local W = actions.avail_w();
    local list = { { key = nil, label = 'Auto' } };
    for _, c in ipairs(actions.CRAFTS) do
        if c.key ~= 'fishing' then
            list[#list + 1] = { key = c.key, gather = c.gather, label = c.label or (c.key:sub(1, 1):upper() .. c.key:sub(2)) };
        end
    end
    local x = 0;
    for i, c in ipairs(list) do
        local on = (s.craft == c.key) or (c.key == nil and s.craft == 'fishing');
        local bw = text_w(c.label) + actions.sc(20);
        if i > 1 then
            local row = c.gather and not list[i - 1].gather;             -- (gathering starts its own row)
            if row or x + bw + 6 > W then x = 0; else imgui.SameLine(0, 6); end
        end
        if x == 0 then imgui.SetCursorPosX(x0 + actions.sc(8)); end
        if accent_button(c.label .. '##craft_' .. i, { bw, actions.sc(26) }, on) then
            s.craft, ui.dirty = c.key, true;
            pcall(settings.save);
        end
        if imgui.IsItemHovered() then
            imgui.SetTooltip(c.key and ('Fill the set with your best ' .. c.label:lower() .. ' gear.\n/crafter ' .. c.key .. ' picks it too.')
                or ('The craft you have the most gear for' .. (s.craft == nil and (' (now: ' .. tostring(actions.craft_now()) .. ')') or '') .. '.'));
        end
        x = x + bw + 6;
    end
    local cur = actions.craft_now();                                -- (its versions: 1-5, each with its own picks)
    imgui.SetCursorPosX(x0 + actions.sc(8));
    imgui.AlignTextToFramePadding();
    imgui.TextColored(C.muted, 'Set');
    for n = 1, actions.CRAFT_VERSIONS do
        imgui.SameLine(0, 6);
        if accent_button(tostring(n) .. '##cvar_' .. n, { actions.sc(30), actions.sc(26) }, n == actions.craft_var(cur)) then
            actions.set_craft_var(cur, n);
        end
        if imgui.IsItemHovered() then
            imgui.SetTooltip('Version ' .. n .. ' of your ' .. cur .. ' set, with its own picks (skill-up, HQ, no HQ...).'
                .. string.char(10) .. '/crafter ' .. cur .. ' ' .. n .. ' puts it on.');
        end
    end
    imgui.TextColored(C.muted, 'Click a slot to change a piece. /crafter <craft> <1-5> puts a set on (swaps pause) until /crafter again.');
end
function actions.jug_choice(which)                                    -- BST: which jug this set's ability calls
    imgui.SetCursorPosX(imgui.GetCursorPosX() + actions.sc(8));
    imgui.AlignTextToFramePadding();
    local what = (which == 'cb') and 'Call Beast' or 'Bestial Loyalty';
    imgui.TextColored(C.muted, 'Jug for ' .. what .. ':');
    imgui.SameLine(0, 8);
    actions.jug_combo('##jug_' .. which, which, ui.job, actions.sc(300));
    imgui.SameLine(0, 10);
    imgui.TextColored(C.muted, 'In game: ' .. ((which == 'cb') and '/jug' or '/loyaljug') .. ' changes it. Re-export after picking.');
end
function actions.calm_opts()
    if ui.desc and ui.desc.craft == 'fishing' then
        imgui.SetCursorPosX(imgui.GetCursorPosX() + actions.sc(8));
        imgui.TextColored(C.muted, 'Click a slot to change a piece (Range = your rod, Ammo = your bait). /fishing puts this set on (swaps pause) until /fishing again.');
        return;
    end
    if ui.desc and ui.desc.crafting then return actions.craft_opts(); end
    local abbr = JOBS[ui.job];
    if abbr == 'BST' and ui.desc and (ui.desc.id == 'CallBeast' or ui.desc.id == 'BestialLoyalty') and s.jug_pick ~= false then
        actions.jug_choice(ui.desc.id == 'CallBeast' and 'cb' or 'bl');
    end
    local x0, y0 = imgui.GetCursorScreenPos();
    local W = actions.avail_w();
    local sw, shh, rowh = math.floor(actions.sc(30)), math.floor(actions.sc(16)), actions.sc(30);
    local lh = imgui.GetTextLineHeight();
    local x, y = x0 + actions.sc(8), y0;
    local function item(id, label, on, tip)
        local need = sw + actions.sc(8) + text_w(label) + actions.sc(26);
        if x > x0 + actions.sc(8) and x + need > x0 + W then x, y = x0 + actions.sc(8), y + rowh; end
        imgui.SetCursorScreenPos({ x, y + math.floor((rowh - shh) / 2) });
        local cl = actions.switch(id, on, sw, shh);
        if imgui.IsItemHovered() then imgui.SetTooltip(tip); end
        imgui.SetCursorScreenPos({ x + sw + actions.sc(8), y });
        if imgui.InvisibleButton(id .. '_l', { text_w(label), rowh }) then cl = true; end
        local hov = imgui.IsItemHovered();
        if hov then imgui.SetTooltip(tip); end
        imgui.GetWindowDrawList():AddText({ x + sw + actions.sc(8), y + (rowh - lh) / 2 },
            u32(hov and { 1, 1, 1, 1 } or (on and { 1, 1, 1, 0.85 } or { 1, 1, 1, 0.45 })), label);
        x = x + need;
        return cl;
    end
    if item('##c_ign', 'Ignore level', s.ignore_level, 'Use gear above your current level too') then
        s.ignore_level, ui.dirty = not s.ignore_level, true;
        settings.save();
    end
    local am = actions.ammo_swap(abbr);
    if item('##c_ammo', 'Swap ammo', am,
            'On: ' .. abbr .. ' sets put an ammo item on (White Tathlum...).\nOff: they never touch the ammo slot. Re-export after changing it.') then
        s.ammo_swap[abbr] = not am; settings.save(); ui.dirty = true;
    end
    local wp = actions.weapon_swap(abbr);
    if item('##c_weap', 'Swap weapons', wp,
            'On: ' .. abbr .. ' sets can change your weapons.\nOff: they never touch Main / Sub, so your TP is kept.'
            .. ((data.keep_range_songs or {})[abbr] and '\nBRD: off also keeps your instrument (songs too).' or '') .. '\nRe-export after changing it.') then
        s.weapon_swap[abbr] = not wp; settings.save(); ui.dirty = true;
    end
    if abbr == 'BST' then
        local jp = s.jug_pick ~= false;
        if item('##c_jug', 'Pick my jug', jp,
                'On: your exported file puts a jug on for Call Beast / Bestial Loyalty\n(the one you pick with /jug, from the jugs in your bags).'
                .. '\nOff: it never touches the jug, so your own macro picks it.\nRe-export after changing it.') then
            s.jug_pick = not jp; settings.save(); ui.dirty = true;
        end
        if jp then
            local jw = s.jug_window ~= false;
            if item('##c_jugwin', 'Jugs window', jw,
                    'On: the small BST jugs window shows while you are BST\n(pick the Call Beast / Bestial Loyalty jug, SAVE re-exports and reloads).'
                    .. '\nSame as /ygo jugs.') then
                s.jug_window = not jw; settings.save();
            end
        end
    end
    local ls = s.level_sets ~= false;
    if item('##c_lvs', 'Level sync gear', ls,
            'Your exports also hold your best gear for every lower level\n(level sync, leveling, prestige). Re-export after changing it.') then
        s.level_sets = not ls; settings.save();
    end
    local mw = actions.macro_w();                                    -- Macros: at the right end (or on a line of its own)
    local mx = x0 + W - mw - actions.sc(8);
    if mx < x + actions.sc(10) then x, y = x0 + actions.sc(8), y + rowh; mx = x; end
    actions.draw_macro_ctrl(mx, y + rowh / 2);
    imgui.SetCursorScreenPos({ x0, y + rowh + actions.sc(6) });
    imgui.Dummy({ 1, 1 });
end



-- A slot's upgrade (the Best in Slot piece when yours is clearly behind it), or nil
function actions.calm_up(key, c)
    if ui.show_bis or not c then return nil; end
    local ba = ui.bis and ui.bis.assign;
    local b = ba and ba[key];
    if b == nil then return nil; end
    local o = ({ ear1 = 'ear2', ear2 = 'ear1', ring1 = 'ring2', ring2 = 'ring1' })[key];
    local ob = o and ba[o];
    if ob then                                     -- rings / earrings: the pair counts, whichever side each piece is on
        local k, oc = name_key(c.item.name), ui.result and ui.result[o];
        if k == name_key(b.item.name) or k == name_key(ob.item.name) then return nil; end
        if oc and name_key(oc.item.name) == name_key(b.item.name) then b = ob; end   -- (the other side already wears this one)
        if b.score > 0 and c.score / b.score < 0.95 then return b; end
        return nil;
    end
    local r = slot_ratio(key, c.score);
    if r ~= nil and r < 0.95 and name_key(b.item.name) ~= name_key(c.item.name) then return b; end
    return nil;
end

-- A piece's most useful stats for the open set, as a short line: "Haste% +3   Accuracy +15"
function actions.top_stats(item, n)
    local w, list = ui.weights or {}, {};
    for k, v in pairs(item.stats or {}) do
        if w[k] and v * w[k] > 0 then table.insert(list, { k = k, v = v, c = v * w[k] }); end
    end
    table.sort(list, function(a, b) return a.c > b.c; end);
    local parts = {};
    for i = 1, math.min(n or 2, #list) do table.insert(parts, label_of(list[i].k) .. ' ' .. fmt_num(list[i].v)); end
    return table.concat(parts, '   ');
end
-- The hover card of a piece: bag, why it is there, its stats, the upgrade
function actions.calm_tip(def, c, pin, up)
    local it, w = c.item, ui.weights or {};
    local lines = { it.name, def.label .. '  -  ' .. it.where .. (EQUIP_BAGS[it.where] and '' or '   (move it to Inventory / Wardrobe to equip)') };
    local tags = {};
    if ui.show_bis then table.insert(tags, owns(it.name) and 'you own it' or 'not owned yet'); end
    if pin ~= nil and not ui.show_bis then table.insert(tags, 'picked by you');
    elseif ui.forced and ui.forced[def.key] and not ui.show_bis then table.insert(tags, 'picked by a rule'); end
    if it.augmented then table.insert(tags, 'augmented'); end
    if #tags > 0 then table.insert(lines, table.concat(tags, '  -  ')); end
    do                                                               -- (the item's own text, as the game shows it)
        local d = tostring(it.desc or ''):gsub(string.char(13), '');
        if (tonumber(it.level) or 0) > 0 then table.insert(lines, 'Lv.' .. it.level); end
        if d ~= '' then
            table.insert(lines, '');
            for ln in (d .. '\n'):gmatch('([^\n]*)\n') do if ln ~= '' then table.insert(lines, '   ' .. ln); end end
        end
    end
    local keys = {};
    for k, v in pairs(it.stats or {}) do if w[k] and v ~= 0 then table.insert(keys, k); end end
    table.sort(keys, function(a, b) return math.abs((it.stats[a] or 0) * w[a]) > math.abs((it.stats[b] or 0) * w[b]); end);
    if #keys > 0 then
        table.insert(lines, '');
        for i = 1, math.min(8, #keys) do table.insert(lines, string.format('   %-14s %s', label_of(keys[i]), fmt_num(it.stats[keys[i]]))); end
    end
    local tod_ = data and data.time_stats and data.time_stats[(it.name or ''):lower()];
    if tod_ then                                                     -- (stats that depend on the time of day: shown apart - by day / at night)
        local function part(t) local p_ = {}; for k, v in pairs(t or {}) do p_[#p_ + 1] = label_of(k) .. ' ' .. fmt_num(v); end return table.concat(p_, ', '); end
        table.insert(lines, '');
        table.insert(lines, '   By day (06:00-17:59):    ' .. part(tod_.day));
        table.insert(lines, '   At night (18:00-05:59):  ' .. part(tod_.night));
        if ui.desc and ui.desc.tod then table.insert(lines, '   (this set counts the ' .. ((ui.desc.tod == 'night') and 'night' or 'day') .. ' ones)'); end
    end
    if up then table.insert(lines, ''); table.insert(lines, 'Upgrade: ' .. up.item.name); end
    if not ui.show_bis then table.insert(lines, ''); table.insert(lines, 'Click to choose a different piece'); end
    imgui.SetTooltip((table.concat(lines, '\n'):gsub('%%', '%%%%')));
end

-- One slot: its name, the icon, the piece; the upgrade word, a dot for your own pick, the arrow while hovered
function actions.calm_row(def, active)
    local key = def.key;
    local unused = (not active) or (ui.previewing and (key == 'main' or key == 'sub'));
    local c = ui.show_bis and (ui.bis and ui.bis.assign and ui.bis.assign[key]) or (ui.result and ui.result[key]);
    if unused then c = nil; end
    local pin = (ui.pins[ui.ctx] or {})[key];
    local can_pick = not ui.show_bis and not (ui.previewing and def.weapon) and (not unused or def.weapon or def.ranged);
    local x, y = imgui.GetCursorScreenPos();
    local w, h = actions.avail_w(), actions.sc(44);
    if imgui.InvisibleButton('##crow_' .. key, { w, h }) and can_pick then imgui.OpenPopup('pick_' .. key); end
    local hov = imgui.IsItemHovered();
    if can_pick then draw_picker(def); end
    local dl = imgui.GetWindowDrawList();
    local lh = imgui.GetTextLineHeight();
    if hov and can_pick then dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, 0.045 }), actions.sc(10)); end
    imgui.SetWindowFontScale(0.84);
    local slh = imgui.GetTextLineHeight();
    dl:AddText({ x + actions.sc(8), y + (h - slh) / 2 }, u32(actions.CALM_SOFT), def.label);
    imgui.SetWindowFontScale(1.0);
    local isz = actions.sc(32);
    local ix, iy = x + actions.sc(58), y + math.floor((h - isz) / 2);
    dl:AddRectFilled({ ix, iy }, { ix + isz, iy + isz }, u32({ 0, 0, 0, unused and 0.15 or 0.30 }), actions.sc(7));
    local ic = c and item_icon(c.item.id);
    if ic then dl:AddImage(ic.ptr, { ix + 1, iy + 1 }, { ix + isz - 1, iy + isz - 1 }); end
    local rx = x + w - actions.sc(10);
    if hov and can_pick then                                         -- the arrow: choose another piece
        local cx, cy = rx - 5, y + h / 2 + 1;
        dl:AddLine({ cx - 4, cy - 2 }, { cx, cy + 2 }, u32(C.text), 1.5);
        dl:AddLine({ cx, cy + 2 }, { cx + 4, cy - 2 }, u32(C.text), 1.5);
        rx = rx - actions.sc(20);
    end
    if ui.show_bis and c then
        imgui.SetWindowFontScale(0.84);
        local own = owns(c.item.name);
        local t = own and 'owned' or 'not owned yet';
        dl:AddText({ rx - text_w(t), y + (h - imgui.GetTextLineHeight()) / 2 }, u32(own and C.green or { 1, 1, 1, 0.38 }), t);
        rx = rx - text_w(t) - actions.sc(8);
        imgui.SetWindowFontScale(1.0);
    end
    local up = actions.calm_up(key, c);
    if up then
        imgui.SetWindowFontScale(0.84);
        local t = 'upgrade';
        dl:AddText({ rx - text_w(t), y + (h - imgui.GetTextLineHeight()) / 2 }, u32(C.gold), t);
        rx = rx - text_w(t) - actions.sc(8);
        imgui.SetWindowFontScale(1.0);
    end
    if pin ~= nil and not ui.show_bis then                           -- your own pick: a small gold dot
        dl:AddCircleFilled({ rx - 3, y + h / 2 }, 3, u32(C.gold), 12);
        rx = rx - actions.sc(14);
    end
    local name, ncol;
    if unused then
        name, ncol = (def.weapon or def.ranged) and 'not swapped' or 'not used in this set', { 1, 1, 1, 0.32 };
    elseif c then
        name = c.item.name;
        ncol = EQUIP_BAGS[c.item.where] and { 1, 1, 1, 0.95 } or C.red;
        if ui.show_bis then ncol = owns(c.item.name) and { 1, 1, 1, 0.95 } or { 1, 1, 1, 0.50 }; end
    else
        name, ncol = (pin == false) and 'left empty' or 'nothing useful', { 1, 1, 1, 0.32 };
    end
    local tx = ix + isz + actions.sc(12);
    local st = c and actions.top_stats(c.item, 2) or '';
    dl:PushClipRect({ tx, y }, { math.max(tx + 1, rx - 4), y + h }, true);
    if st ~= '' then                                                 -- the name, and its best stats for this set under it
        imgui.SetWindowFontScale(0.82);
        local slh2 = imgui.GetTextLineHeight();
        imgui.SetWindowFontScale(1.0);
        local top = y + (h - lh - slh2 - 1) / 2;
        dl:AddText({ tx, top }, u32(ncol), name);
        imgui.SetWindowFontScale(0.82);
        dl:AddText({ tx, top + lh + 1 }, u32({ 1, 1, 1, ui.show_bis and not owns(c.item.name) and 0.30 or 0.50 }), st);
        imgui.SetWindowFontScale(1.0);
    else
        dl:AddText({ tx, y + (h - lh) / 2 }, u32(ncol), name);
    end
    dl:PopClipRect();
    if hov and c and not imgui.IsPopupOpen('pick_' .. key) then actions.calm_tip(def, c, pin, up);
    elseif hov and can_pick and not imgui.IsPopupOpen('pick_' .. key) then imgui.SetTooltip('Click to choose a piece for ' .. def.label); end
end

-- The set's totals as one quiet line (the names soft, the numbers in their colour), wrapping; then "N upgrades"
function actions.calm_totals(nup)
    local assign = (ui.show_bis and ui.bis and ui.bis.assign) or ui.result;
    if not (assign and ui.weights) then return; end
    local totals = set_totals(assign, ui.weights);
    local keys = {};
    for k in pairs(totals) do table.insert(keys, k); end
    table.sort(keys, function(a, b) return math.abs(ui.weights[a]) > math.abs(ui.weights[b]); end);
    local caps = ui.desc.caps or {};
    local dl = imgui.GetWindowDrawList();
    local x0, y = imgui.GetCursorScreenPos();
    local right = x0 + actions.avail_w();
    local lh = imgui.GetTextLineHeight();
    local x, gap = x0, actions.sc(18);
    local function put(parts)
        local tw = 0;
        for _, pt in ipairs(parts) do tw = tw + text_w(pt[1]); end
        if x > x0 and x + tw > right then x, y = x0, y + lh + actions.sc(4); end
        for _, pt in ipairs(parts) do dl:AddText({ x, y }, u32(pt[2]), pt[1]); x = x + text_w(pt[1]); end
        x = x + gap;
    end
    for i = 1, math.min(#keys, 12) do
        local k, v = keys[i], totals[keys[i]];
        local val, col;
        if caps[k] then
            local at = (caps[k] >= 0 and v >= caps[k]) or (caps[k] < 0 and v <= caps[k]);
            val, col = string.format('%s/%d', fmt_num(v), caps[k]), at and C.gold or C.green;
        else
            val, col = fmt_num(v), ((v > 0) == (ui.weights[k] > 0)) and C.green or C.red;
        end
        put({ { label_of(k) .. ' ', { 1, 1, 1, 0.55 } }, { val, col } });
    end
    if nup and nup > 0 then put({ { string.format('%d upgrade%s', nup, nup == 1 and '' or 's'), C.gold } }); end
    imgui.SetCursorScreenPos({ x0, y + lh + actions.sc(4) });
    imgui.Dummy({ 1, 1 });
end

-- The open set: title, LEVEL and Best in slot; one quiet line under it; the totals; the gear lists
function actions.calm_sheet()
    local d = ui.desc;
    if d == nil then imgui.TextColored(C.muted, 'No sets defined for this job in data.lua.'); return; end
    local col = ui.show_bis and TIER_ORANGE or (set_ratio() and tier(set_ratio()) or C.text);
    actions.hero_begin();
    local y0 = imgui.GetCursorPosY();
    title_text(d.label, 1.3, col);
    if ui.show_bis then                                              -- (a badge: you're looking at Best in Slot)
        local tx1, ty1 = imgui.GetItemRectMax();
        local _, ty0 = imgui.GetItemRectMin();
        if type(tx1) == 'table' then tx1, ty1 = tx1.x or tx1[1], tx1.y or tx1[2]; end
        if type(ty0) == 'table' then ty0 = ty0.y or ty0[2]; end
        imgui.SetWindowFontScale(0.80);
        local bt = 'BEST IN SLOT';
        local bw2, bh2 = text_w(bt) + actions.sc(16), imgui.GetTextLineHeight() + actions.sc(6);
        local bx, by = tx1 + actions.sc(12), (ty0 + ty1) / 2 - bh2 / 2;
        local dlb, c = imgui.GetWindowDrawList(), actions.BIS_COL;
        local pulse = 0.80 + 0.20 * math.sin(os.clock() * 3);
        dlb:AddRectFilled({ bx, by }, { bx + bw2, by + bh2 }, u32({ c[1], c[2], c[3], 0.90 * pulse }), bh2 / 2);
        dlb:AddText({ bx + actions.sc(8), by + actions.sc(3) }, u32({ 0.10, 0.06, 0.03, 1 }), bt);
        imgui.SetWindowFontScale(1.0);
    end
    if imgui.IsItemHovered() then
        local lines = { 'The colour of the set name shows how close it is to Best in Slot.' };
        score_legend(lines);
        imgui.SetTooltip((table.concat(lines, '\n'):gsub('%%', '%%%%')));
    end
    if not (d.lockstyle or d.dwpair or d.leveling or d.info) then
        local bl = ui.show_bis and 'Back to my set' or 'Best in slot';
        local need = actions.level_ctrl_w() + actions.sc(14) + actions.calm_pill_w(bl) + actions.sc(14);
        imgui.SameLine(math.max(imgui.GetCursorPosX() + 10, imgui.GetWindowWidth() - need - actions.sc(14)));
        imgui.SetCursorPosY(y0);
        actions.draw_level_ctrl();
        imgui.SameLine(0, actions.sc(14));
        imgui.SetCursorPosY(y0 + 1);
        if actions.calm_pill('##calm_bis', bl, { solid = ui.show_bis and actions.BIS_COL or nil, quiet = true }) then
            ui.show_bis, ui.bis_t = not ui.show_bis, os.clock();
        end
        if imgui.IsItemHovered() then
            imgui.SetTooltip(ui.show_bis and 'Back to your own set.' or 'Show the Best in Slot set for this job and set,\nincluding pieces you do not own yet.');
        end
    else
        ui.show_bis = false;
    end
    local sub = (d.lockstyle and 'Your look') or category(d);
    sub = sub .. '   -   exported as ' .. d.name;
    local caps = {};
    for k, v in pairs(d.caps or {}) do table.insert(caps, string.format('%s %d', label_of(k), v)); end
    if #caps > 0 then table.sort(caps); sub = sub .. '   -   caps ' .. table.concat(caps, ', '); end
    if d.kind == 'ws' and d.ws then
        local mods = {};
        for k, v in pairs(d.ws.mods or {}) do table.insert(mods, string.format('%s %d%%', k:upper(), math.floor(v * 100 + 0.5))); end
        sub = sub .. '   -   ' .. (d.ws.kind or 'physical') .. ', ' .. (d.ws.hits or 1) .. ' hit' .. ((d.ws.hits or 1) > 1 and 's' or '')
            .. (d.ws.crit and ', crit' or '') .. (#mods > 0 and (', ' .. table.concat(mods, ' ')) or '');
    end
    if ui.show_bis then
        imgui.TextColored({ actions.BIS_COL[1], actions.BIS_COL[2], actions.BIS_COL[3], 0.95 },
            'Best in Slot view: the best gear in the game for this set. Pieces you don\'t own yet are dimmed.');
    else
        imgui.TextColored({ 1, 1, 1, 0.45 }, sub);
    end
    if ui.previewing then
        imgui.TextColored(C.aug, string.format('Level %d preview: what you wear at level %d (weapons stay). Picks you make now count at level %d and below.',
            ui.previewing, ui.previewing, ui.previewing));
    end
    imgui.Dummy({ 1, actions.sc(6) });
    if d.info or d.dwpair then actions.hero_end(); imgui.Dummy({ 1, actions.sc(6) }); end
    if d.info then
        for i, name in ipairs(d.info) do
            imgui.TextColored(C.gold_dim, string.format('%2d', i));
            imgui.SameLine(0, 12);
            imgui.Text(name);
        end
        imgui.TextColored(C.muted, 'Attachments are chosen in the automaton menu. They are not gear, so they are not exported.');
        return;
    end
    if d.dwpair then
        imgui.PushTextWrapPos(imgui.GetCursorPosX() + 640);
        imgui.TextColored(C.text, 'Pick the two weapons you fight with when your subjob is NIN or DNC. While you sub NIN or DNC '
            .. 'they go on and stay on in every set, so changing sets never costs you TP.');
        imgui.TextColored(C.muted, 'Leave both empty and nothing changes. Re-export after picking them.');
        imgui.PopTextWrapPos();
        imgui.Spacing();
        actions.draw_dw_pair();
        return;
    end
    actions.draw_dw_pair();
    local active, by_key = {}, {};
    for _, def in ipairs(SLOTS) do by_key[def.key] = def; end
    for _, def in ipairs(active_slots(d, ui.show_bis)) do active[def.key] = true; end
    local nup = 0;
    for _, def in ipairs(SLOTS) do
        local c = ui.result and ui.result[def.key];
        if active[def.key] and actions.calm_up(def.key, c) then nup = nup + 1; end
    end
    actions.calm_totals(nup);
    actions.hero_end();
    imgui.Dummy({ 1, actions.sc(2) });
    actions.calm_opts();
    -- the gear on glass cards (the /yui panel's cards): Armor | Accessories, then Weapons across
    local RH = actions.sc(44);
    local obi_it = nil;                                              -- (BLU magical: the weather obi you own)
    if d.obi then
        for _, item in ipairs(owned) do
            local n = item.name:lower();
            if n == (data.obi_all or ''):lower() then obi_it = item; break; end
            for _, o in pairs(data.obis or {}) do if n == o.obi:lower() then obi_it = obi_it or item; end end
        end
    end
    local function card(id, title, keys, cols, h)
        imgui.PushStyleColor(ImGuiCol_ChildBg, C.card);
        imgui.PushStyleColor(ImGuiCol_Border, { 0, 0, 0, 0 });
        if imgui.BeginChild('ygo_calm_' .. id, { 0, h }, true, bit.bor(ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse)) then
            pcall(actions.glass_edge);
            local fl = actions.bis_flash();
            if ui.show_bis or fl > 0 then
                local cx0, cy0 = imgui.GetWindowPos();
                local cw0, ch0 = imgui.GetWindowSize();
                if type(cx0) == 'table' then cx0, cy0 = cx0.x or cx0[1], cx0.y or cx0[2]; end
                if type(cw0) == 'table' then cw0, ch0 = cw0.x or cw0[1], cw0.y or cw0[2]; end
                local c, dlc = actions.BIS_COL, imgui.GetWindowDrawList();
                if fl > 0 then dlc:AddRectFilled({ cx0, cy0 }, { cx0 + cw0, cy0 + ch0 }, u32({ c[1], c[2], c[3], 0.16 * fl }), 16); end
                if ui.show_bis then
                    local a = 0.45 + 0.15 * math.sin(os.clock() * 2.2);
                    dlc:AddRect({ cx0 + 0.5, cy0 + 0.5 }, { cx0 + cw0 - 0.5, cy0 + ch0 - 0.5 }, u32({ c[1], c[2], c[3], a }), 16,
                        (ImDrawFlags_RoundCornersAll or ImDrawCornerFlags_All or 15), 1.4);
                end
            end
            imgui.SetWindowFontScale(0.84);
            imgui.TextColored(ui.show_bis and { actions.BIS_COL[1], actions.BIS_COL[2], actions.BIS_COL[3], 0.85 } or actions.CALM_SOFT, title:upper());
            imgui.SetWindowFontScale(1.0);
            if cols > 1 and imgui.BeginTable('ygo_calm_t_' .. id, cols, ImGuiTableFlags_SizingStretchSame) then
                for _, k in ipairs(keys) do imgui.TableNextColumn(); actions.calm_row(by_key[k], active[k]); end
                imgui.EndTable();
            else
                for _, k in ipairs(keys) do
                    actions.calm_row(by_key[k], active[k]);
                    if k == 'waist' and d.obi then actions.calm_obi_row(obi_it); end
                end
            end
        end
        imgui.EndChild();
        imgui.PopStyleColor(2);
    end
    local narm = #actions.CALM_ARMOR + (d.obi and 1 or 0);
    local head = actions.sc(22) + 30;                           -- (the card's title + its padding)
    local wide = actions.avail_w() > actions.sc(640);
    if wide and imgui.BeginTable('ygo_calm_cols', 2, ImGuiTableFlags_SizingStretchSame) then
        local h = head + narm * (RH + 8);
        imgui.TableNextColumn();
        card('armor', 'Armor', actions.CALM_ARMOR, 1, h);
        imgui.TableNextColumn();
        card('acc', 'Accessories', actions.CALM_ACC, 1, h);
        imgui.EndTable();
        imgui.Dummy({ 1, actions.sc(4) });
        card('weap', 'Weapons', actions.CALM_WEAP, 2, head + 2 * (RH + 8));
    else
        card('armor', 'Armor', actions.CALM_ARMOR, 1, head + narm * (RH + 8));
        imgui.Dummy({ 1, actions.sc(4) });
        card('acc', 'Accessories', actions.CALM_ACC, 1, head + #actions.CALM_ACC * (RH + 8));
        imgui.Dummy({ 1, actions.sc(4) });
        card('weap', 'Weapons', actions.CALM_WEAP, 1, head + #actions.CALM_WEAP * (RH + 8));
    end
end

-- BLU magical: the weather obi as a row like the others (under Waist): worn instead of the waist on weather, day or storm
function actions.calm_obi_row(it)
    local x, y = imgui.GetCursorScreenPos();
    local w, h = actions.avail_w(), actions.sc(44);
    imgui.InvisibleButton('##crow_obi', { w, h });
    local hov = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    local lh = imgui.GetTextLineHeight();
    if hov then dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, 0.045 }), actions.sc(10)); end
    imgui.SetWindowFontScale(0.84);
    local slh = imgui.GetTextLineHeight();
    dl:AddText({ x + actions.sc(8), y + (h - slh) / 2 }, u32(actions.CALM_SOFT), 'Weather');
    imgui.SetWindowFontScale(1.0);
    local isz = actions.sc(32);
    local ix, iy = x + actions.sc(58), y + math.floor((h - isz) / 2);
    dl:AddRectFilled({ ix, iy }, { ix + isz, iy + isz }, u32({ 0, 0, 0, 0.30 }), actions.sc(7));
    local ic = it and item_icon(it.id);
    if ic then dl:AddImage(ic.ptr, { ix + 1, iy + 1 }, { ix + isz - 1, iy + isz - 1 }); end
    local tx = ix + isz + actions.sc(12);
    imgui.SetWindowFontScale(0.82);
    local slh2 = imgui.GetTextLineHeight();
    imgui.SetWindowFontScale(1.0);
    local top = y + (h - lh - slh2 - 1) / 2;
    dl:AddText({ tx, top }, u32(it and { 1, 1, 1, 0.95 } or { 1, 1, 1, 0.40 }), it and it.name or (data.obi_all or 'Hachirin-no-Obi'));
    imgui.SetWindowFontScale(0.82);
    dl:AddText({ tx, top + lh + 1 }, u32({ 1, 1, 1, 0.50 }), it and 'Waist on weather, day or storm' or 'not owned yet');
    imgui.SetWindowFontScale(1.0);
    if hov then
        imgui.SetTooltip('Weather obi: put on instead of the waist above when the spell\'s element matches\nthe weather, your storm spell (Sandstorm, Voidstorm...) or the day.');
    end
end

-- The bottom line: Rescan, Bag check, Import, Reset picks on the left; Equip in game and Export on the right
function actions.calm_footer()
    local h = actions.sc(28);
    imgui.SetCursorPosY(imgui.GetWindowHeight() - h - actions.sc(14));
    imgui.SetCursorPosX(imgui.GetCursorPosX() + 2);
    if actions.calm_pill('##c_bag', 'Bag check', { quiet = true }) then
        ui.bag_open = true;
        if ui.bag == nil or ui.bag.job ~= ui.job then actions.bag_check(false); end
    end
    if imgui.IsItemHovered() then imgui.SetTooltip('Gear your sets use that is in a bag you can\'t equip from\n(Mog Safe, Storage, Locker, Satchel, Sack, Case)'); end
    imgui.SameLine(0, actions.sc(6));
    if actions.calm_pill('##c_import', 'Import', { quiet = true, arrow = true }) then imgui.OpenPopup('ygo_import_menu'); end
    actions.import_menu();
    if next(ui.pins[ui.ctx] or {}) ~= nil then
        imgui.SameLine(0, actions.sc(6));
        if actions.calm_pill('##c_reset', 'Reset picks', { quiet = true }) then ui.pins[ui.ctx] = nil; ui.dirty = true; settings.save(); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Back to automatic for this set'); end
    end
    local lock = ui.desc and ui.desc.lockstyle;
    local el = lock and 'Apply lockstyle' or 'Equip in game';
    local scw = actions.stepper_w(text_w('300%') + actions.sc(14), actions.sc(26)) + (actions.big() and 0 or (text_w('Window scale') + 10));
    local rw = scw + actions.sc(18) + actions.calm_pill_w(el) + actions.sc(8) + actions.calm_pill_w('Export', true) + actions.sc(6);
    imgui.SameLine(math.max(imgui.GetCursorPosX() + 10, imgui.GetWindowWidth() - rw - actions.sc(10)));
    actions.draw_scale_control();
    imgui.SameLine(0, actions.sc(18));
    if actions.calm_pill('##c_equip', el, { quiet = true }) then
        if lock then
            if ui.job == main_job() then look.apply(ui.job, false);
            else msg('Change to ' .. JOBS[ui.job] .. ' to lock this look on (it goes on by itself when you do).'); end
        else
            equip_current_set();
        end
    end
    if imgui.IsItemHovered() then
        imgui.SetTooltip(lock and 'Locks this look on your character (/ygo lockstyle).\nIt also goes back on by itself after login and every job change.'
            or 'Puts this set on your character right now (/equip),\nso you can see it. Weapons in the set reset TP.');
    end
    imgui.SameLine(0, actions.sc(8));
    if actions.calm_pill('##c_export', 'Export', { sel = true, arrow = true }) then imgui.OpenPopup('ygo_export_menu'); end
    actions.export_menu();
end

function actions.calm_full()
    ui.footer_extra = 0;
    draw_header();
    imgui.Spacing();
    draw_sidebar();
    imgui.SameLine(0, actions.sc(14));
    if imgui.BeginChild('ygo_calm_main', { 0, -actions.sc(54) }, false) then
        local cx, cy = imgui.GetWindowPos();
        local cw, ch = imgui.GetWindowSize();
        if type(cx) == 'table' then cx, cy = cx.x or cx[1], cx.y or cx[2]; end
        if type(cw) == 'table' then cw, ch = cw.x or cw[1], cw.y or cw[2]; end
        ui.content_clip = { cx, cy, cx + cw, cy + ch };
        actions.calm_sheet();
    end
    imgui.EndChild();
    actions.calm_footer();
end

local function draw_full()
    imgui.SetNextWindowSize({ 1180, 860 }, ImGuiCond_FirstUseEver);
    pcall(actions.res_place, 'main');                                -- (Follow the resolution: the window's place and size)
    local mw, mh = actions.min_wh();                                 -- (Big screen layout: narrower)
    imgui.SetNextWindowSizeConstraints({ actions.sc(mw), actions.sc(mh) }, { 4000, 4000 });
    if imgui.Begin('YunaGearOpt##main', ui.open, bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse)) then
        pcall(actions.res_note, 'main', true);
        pcall(actions.keep_rect);
        pcall(actions.scale_wheel);                                  -- (Ctrl + mouse wheel: Window scale)
        pcall(actions.fx_frame);                                     -- the Look's frame (YunaUI looks: a glowing edge)
        actions.calm_full();
    end
    imgui.End();
end

----------------------------------------------------------------------------------------------------
-- UI: compact window
----------------------------------------------------------------------------------------------------
local function draw_lazy()
    imgui.SetNextWindowSize({ actions.sc(380), 0 }, ImGuiCond_Always);   -- (grows with Window scale)
    pcall(actions.res_place, 'lazy');
    if imgui.Begin('YunaGearOpt##lazy', ui.open, bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse,
            ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoScrollbar)) then
        pcall(actions.res_note, 'lazy', false);
        pcall(actions.keep_rect);
        title_text('YUNA', 1.15, C.text);
        imgui.SameLine(0, 4);
        title_text('GEAROPT', 1.15, C.gold);
        imgui.SameLine(0, 8);
        imgui.TextColored(C.muted, 'lazy mode');
        local gb = actions.sc(30);
        imgui.SameLine(imgui.GetWindowWidth() - gb * 2 - actions.sc(16));
        if ghost_button('[ ]##ygo_expand', { gb, actions.sc(24) }) then s.compact = false; settings.save(); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Full mode'); end
        imgui.SameLine(0, 2);
        if ghost_button('X##ygo_lclose', { gb, actions.sc(24) }) then ui.open[1] = false; end

        -- Step 1: job + set
        imgui.TextColored(C.gold_dim, '1  PICK A SET');
        imgui.SameLine();
        imgui.PushItemWidth(actions.sc(80));
        if imgui.BeginCombo('##ljob', JOBS[ui.job]) then
            for i, abbr in ipairs(JOBS) do
                if imgui.Selectable(abbr, i == ui.job) then select_job(i); end
            end
            imgui.EndCombo();
        end
        imgui.PopItemWidth();

        -- Quick buttons for the job's non-WS sets (3 a row, sized to the window), then a WS dropdown
        local n = 0;
        local qw = math.floor((imgui.GetWindowWidth() - actions.sc(28) - 8) / 3);
        for i, d in ipairs(ui.sets) do
            if d.kind ~= 'ws' then
                if n % 3 ~= 0 then imgui.SameLine(0, 4); end
                local label = d.name:gsub('_', ' ');
                if accent_button(label .. '##q' .. i, { qw, actions.sc(26) }, i == ui.set_idx) then ui.set_idx, ui.dirty = i, true; end
                if imgui.IsItemHovered() then imgui.SetTooltip(d.label); end
                n = n + 1;
            end
        end
        local ws_label = (ui.desc and ui.desc.kind == 'ws') and ui.desc.label:gsub('^WS %- ', '') or 'Weaponskill...';
        imgui.PushItemWidth(-1);
        if imgui.BeginCombo('##lws', ws_label) then
            -- Search box for the weaponskill list (cleared every time it opens)
            ui.ws_search = ui.ws_search or { '' };
            if imgui.IsWindowAppearing() then ui.ws_search[1] = ''; imgui.SetKeyboardFocusHere(); end
            imgui.InputText('##lws_search', ui.ws_search, 64);
            local wf = (ui.ws_search[1] or ''):lower();
            imgui.Separator();
            for i, d in ipairs(ui.sets) do
                if d.kind == 'ws' and (wf == '' or d.label:lower():find(wf, 1, true)) then
                    if imgui.Selectable(d.label:gsub('^WS %- ', '') .. '##lw' .. i, i == ui.set_idx) then ui.set_idx, ui.dirty = i, true; end
                end
            end
            imgui.EndCombo();
        end
        imgui.PopItemWidth();

        -- Step 2: the auto set
        imgui.Spacing();
        imgui.TextColored(C.gold_dim, '2  AUTO GEAR SET');
        imgui.SameLine();
        imgui.TextColored(C.muted, ui.desc and ('  ' .. ui.desc.name) or '');
        imgui.PushStyleColor(ImGuiCol_ChildBg, C.card);
        local slots = ui.desc and active_slots(ui.desc) or {};
        local llh = imgui.GetTextLineHeightWithSpacing and imgui.GetTextLineHeightWithSpacing() or (imgui.GetTextLineHeight() + 4);
        local lcol = 0;                                              -- (the slot names' column: as wide as the longest one)
        for _, def in ipairs(slots) do lcol = math.max(lcol, text_w(def.label)); end
        if imgui.BeginChild('ygo_lazy_set', { 0, #slots * llh * 1.08 + actions.sc(16) }, true, ImGuiWindowFlags_NoScrollbar) then
            imgui.SetWindowFontScale(1.05);
            for _, def in ipairs(slots) do
                local c = ui.result and ui.result[def.key];
                imgui.TextColored(C.gold_dim, def.label);
                imgui.SameLine(lcol * 1.05 + actions.sc(22));
                if c then
                    imgui.TextColored(EQUIP_BAGS[c.item.where] and C.text or C.red, c.item.name);
                    if imgui.IsItemHovered() then item_tooltip(c.item); end
                    if c.item.augmented then imgui.SameLine(); imgui.TextColored(C.aug, 'AUG'); end
                else
                    imgui.TextColored(C.muted, '-');
                end
            end
        end
        imgui.EndChild();
        imgui.PopStyleColor();

        do
            -- Set quality as a color bar only (no number)
            local ratio = set_ratio();
            imgui.PushStyleColor(ImGuiCol_PlotHistogram, tier(ratio));
            imgui.ProgressBar(ratio and math.min(1, ratio) or 0, { -1, 4 }, '');
            imgui.PopStyleColor();
            if imgui.IsItemHovered() then
                local lines = { 'Your set compared with the best gear in the game for this set.' };
                score_legend(lines);
                imgui.SetTooltip((table.concat(lines, '\n'):gsub('%%', '%%%%')));
            end
        end

        -- Step 3: actions
        imgui.Spacing();
        imgui.TextColored(C.gold_dim, '3  GO');
        if accent_button('EQUIP IN GAME', { -1, actions.sc(32) }, true) then equip_current_set(); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Put this set on right now so you can see it.'); end
        imgui.TextColored(C.muted, 'Export every set for this job:');
        local bw = math.floor((imgui.GetWindowWidth() - 28 - 12) / 3);
        if imgui.Button('XML##lx', { bw, actions.sc(30) }) then ask_export('xml'); end
        if imgui.IsItemHovered() then imgui.SetTooltip('LegacyAC (Ashita)'); end
        imgui.SameLine(0, 6);
        if imgui.Button('LAC##ll', { bw, actions.sc(30) }) then ask_export('lac'); end
        if imgui.IsItemHovered() then imgui.SetTooltip('LuAshitacast (Ashita)'); end
        imgui.SameLine(0, 6);
        if imgui.Button('GEARSWAP##lg', { bw, actions.sc(30) }) then ask_export('gs'); end
        if imgui.IsItemHovered() then imgui.SetTooltip('GearSwap (Windower)'); end
    end
    imgui.End();
end

local NOTICE_TEXT = 'YunaGearOpt builds your sets by reading item descriptions and augment data, '
    .. 'so some items or stats may not always be 100% accurate.';
local NOTICE_TEXT_2 = 'Always double-check the results, and use the pieces you know are most valuable for your sets.';

local function draw_notice()
    if not ui.notice then ui.notice_f = nil; return; end
    local cx, cy = 640, 360;
    pcall(function()
        local io = imgui.GetIO();
        cx, cy = io.DisplaySize.x / 2, io.DisplaySize.y / 2;
    end);
    imgui.SetNextWindowPos({ cx, cy }, ImGuiCond_Appearing, { 0.5, 0.5 });
    if not ui.notice_f then imgui.SetNextWindowFocus(); ui.notice_f = true; end   -- (only when it opens: every frame broke clicks)
    imgui.PushStyleColor(ImGuiCol_Border, C.gold);
    if imgui.Begin('YunaGearOpt##notice', { true }, bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse,
            ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoScrollbar)) then
        title_text('YUNA', 1.15, C.text);
        imgui.SameLine(0, 4);
        title_text('GEAROPT', 1.15, C.gold);
        imgui.Spacing();
        imgui.Separator();
        imgui.Spacing();
        title_text('Heads up!', 1.15, C.gold);
        imgui.Spacing();
        imgui.PushTextWrapPos(imgui.GetCursorPosX() + 380);
        imgui.TextColored(C.text, NOTICE_TEXT);
        imgui.Spacing();
        imgui.TextColored(C.text, NOTICE_TEXT_2);
        imgui.PopTextWrapPos();
        imgui.Spacing();
        local hide = { s.hide_notice };
        if imgui.Checkbox("Don't show this again", hide) then s.hide_notice = hide[1]; settings.save(); end
        imgui.Spacing();
        if accent_button('Got it', { 380, 30 }, true) then ui.notice = false; end
    end
    imgui.End();
    imgui.PopStyleColor();
end

-- Segoe UI, the font VanaCore's windows use. Windows ships it, so nothing is bundled: it's read from the Fonts folder.
-- Loaded once when the addon loads (as other addons do); if it isn't there, the game's ImGui font is kept.
function actions.load_font()
    ui.font, ui.fonts = nil, {};
    local dir = (os.getenv('WINDIR') or 'C:\\Windows') .. '\\Fonts\\';
    for _, name in ipairs({ 'segoeui.ttf', 'SegUIVar.ttf' }) do
        local f = io.open(dir .. name, 'rb');
        if f then
            f:close();
            local ok, font = pcall(imgui.AddFontFromFileTTF, dir .. name, 17);
            if ok and font then
                ui.font = font;
                ui.fonts[17] = font;
                -- the other sizes Window scale can pick (older ImGui needs each size loaded once, at load)
                if font.LegacySize == nil then
                    for _, sc in ipairs(actions.SCALES) do
                        local sz = math.floor(17 * sc + 0.5);
                        if ui.fonts[sz] == nil then
                            local ok2, f2 = pcall(imgui.AddFontFromFileTTF, dir .. name, sz);
                            if ok2 and f2 then ui.fonts[sz] = f2; end
                        end
                    end
                end
                pcall(actions.load_adventor, font);                  -- the YunaUI looks' font
                -- Bahnschrift (titles, job buttons) and Segoe UI Semibold (set names): also Windows' own fonts
                ui.fonts_b, ui.fonts_sb = {}, {};
                for _, fam in ipairs({ { ui.fonts_b, 'bahnschrift.ttf' }, { ui.fonts_sb, 'seguisb.ttf' } }) do
                    local fh = io.open(dir .. fam[2], 'rb');
                    if fh then
                        fh:close();
                        local sizes = { 17 };
                        if font.LegacySize == nil then
                            for _, sc in ipairs(actions.SCALES) do table.insert(sizes, math.floor(17 * sc + 0.5)); end
                        end
                        for _, sz in ipairs(sizes) do
                            if fam[1][sz] == nil then
                                local ok3, f3 = pcall(imgui.AddFontFromFileTTF, dir .. fam[2], sz);
                                if ok3 and f3 then fam[1][sz] = f3; end
                            end
                        end
                    end
                end
                ui.seg = { font = ui.font, fonts = ui.fonts, b = ui.fonts_b, sb = ui.fonts_sb };   -- (Classic's fonts, to go back to)
                ui.theme_applied = nil;
                return;
            end
        end
    end
end

-- Push one of the extra fonts at the current Window scale: 'b' = Bahnschrift, 'sb' = Segoe UI Semibold.
-- Returns true when pushed (then call imgui.PopFont()); false = the normal font stays.
function actions.push_kind(kind)
    local fam = (kind == 'b' and ui.fonts_b) or (kind == 'sb' and ui.fonts_sb) or nil;
    if fam == nil then return false; end
    local size = math.floor(17 * actions.scale() + 0.5);
    local f = fam[size] or fam[17];
    if f == nil then return false; end
    if f.LegacySize ~= nil then return (pcall(imgui.PushFont, f, size * (ui.font_k or 1))); end
    return (pcall(imgui.PushFont, f));
end

-- A section icon from the smooth pictures in images/icons (white, tinted to col), at the exact pixel size closest
-- to 16 * k * Window scale; falls back to the line-drawn icon if a picture can't load.
actions.ICON_FILE = { Melee = 'melee', Weaponskills = 'ws', Precast = 'precast', Magic = 'magic', Abilities = 'abilities', Subjob = 'magic' };
actions.ICON_SIZES = { 16, 20, 24, 32, 40, 48 };
function actions.cat_icon(dl, cat, cx, cy, col, k)
    k = k or 1;
    local want = 16 * k * actions.scale();
    local n = actions.ICON_SIZES[#actions.ICON_SIZES];
    for _, sz in ipairs(actions.ICON_SIZES) do
        if sz >= want - 1 then n = sz; break; end
    end
    local tex = logo_texture('icons/' .. (actions.ICON_FILE[cat] or 'defense') .. '_' .. n .. '.png');
    if tex == nil then return actions.cat_icon_vec(dl, cat, cx, cy, col, k); end
    local x, y = math.floor(cx - n / 2 + 0.5), math.floor(cy - n / 2 + 0.5);       -- whole pixels: no blur
    local ok = pcall(function() dl:AddImage(tex.ptr, { x, y }, { x + n, y + n }, { 0, 0 }, { 1, 1 }, u32(col)); end);
    if not ok then dl:AddImage(tex.ptr, { x, y }, { x + n, y + n }); end
end

-- The old line-drawn icon (only used if the pictures are missing)
function actions.cat_icon_vec(dl, cat, cx, cy, col, k)
    k = k or 1;
    local c = u32(col);
    local function P(x, y) return { cx + x * k, cy + y * k }; end
    local function L(x1, y1, x2, y2, t) dl:AddLine(P(x1, y1), P(x2, y2), c, t * k); end
    local function T(x1, y1, x2, y2, x3, y3) dl:AddTriangleFilled(P(x1, y1), P(x2, y2), P(x3, y3), c); end
    if cat == 'Melee' then                                                       -- sword
        L(-4, 4, 5, -5, 2);
        L(-5, 0, 0, 5, 1.8);
        dl:AddCircleFilled(P(-5.5, 5.5), 1.6 * k, c, 10);
    elseif cat == 'Weaponskills' then                                            -- star
        T(-6, 0, 0, -1.6, 0, 1.6); T(6, 0, 0, 1.6, 0, -1.6);
        T(0, -6, 1.6, 0, -1.6, 0); T(0, 6, -1.6, 0, 1.6, 0);
    elseif cat == 'Precast' then                                                 -- hourglass
        T(-4, -5, 4, -5, 0, 0); T(0, 0, 4, 5, -4, 5);
        L(-5, -5.5, 5, -5.5, 1.4); L(-5, 5.5, 5, 5.5, 1.4);
    elseif cat == 'Magic' then                                                   -- wand with a sparkle
        L(-5, 5, 2, -2, 2);
        T(4, -7, 5, -4, 3, -4); T(4, -1, 3, -4, 5, -4);
        T(1, -4, 4, -5, 4, -3); T(7, -4, 4, -3, 4, -5);
    elseif cat == 'Abilities' then                                               -- lightning bolt
        T(2, -6, -4, 1, 0.5, 1); T(-0.5, -1, 4, -1, -2, 6);
    else                                                                         -- shield (Defense & Idle)
        dl:AddRectFilled(P(-4.5, -5), P(4.5, 0), c, 1.5 * k);
        T(-4.5, 0, 4.5, 0, 0, 6);
    end
end

-- Job buttons: full names (tooltip)
actions.JOB_NAMES = { WAR = 'Warrior', MNK = 'Monk', WHM = 'White Mage', BLM = 'Black Mage', RDM = 'Red Mage', THF = 'Thief',
    PLD = 'Paladin', DRK = 'Dark Knight', BST = 'Beastmaster', BRD = 'Bard', RNG = 'Ranger', SAM = 'Samurai', NIN = 'Ninja',
    DRG = 'Dragoon', SMN = 'Summoner', BLU = 'Blue Mage', COR = 'Corsair', PUP = 'Puppetmaster', DNC = 'Dancer',
    SCH = 'Scholar', GEO = 'Geomancer', RUN = 'Rune Fencer' };

-- A job button as GEAROPT-style text: each letter flows periwinkle <-> ice blue (the wave runs across the grid);
-- Neon bottom-left 'L' (selected job, bottom-bar buttons): bar brightening downwards, slanted foot, glossy highlight,
-- glow, and a thin line running off along the bottom
function actions.neon_corner(dl, x, y, w, h, o)
    o = o or {};
    do
        local mx, my = imgui.GetMousePos();
        if type(mx) == 'table' then mx, my = mx.x or mx[1], mx.y or mx[2]; end
        local hov = mx and mx >= x and mx <= x + w and my >= y and my <= y + h;
        local g, rr = C.gold, h / 2;
        dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ g[1], g[2], g[3], hov and 0.16 or 0.08 }), rr);
        dl:AddRect({ x, y }, { x + w, y + h }, u32({ g[1], g[2], g[3], hov and 0.95 or 0.65 }), rr, (ImDrawFlags_RoundCornersAll or ImDrawCornerFlags_All or 15), 1.2);
        return;
    end
    local function col(r, g, b, al) return u32({ r, g, b, al }); end
    -- drawn as a bottom-left corner, then mirrored: fx = the right side, fy = the top
    local function P(px, py) return o.fx and (2 * x + w - px) or px, o.fy and (2 * y + h - py) or py; end
    local function rect(ax, ay, bx, by, cul, cur, cbr, cbl)
        local x0, y0 = P(ax, ay);
        local x1, y1 = P(bx, by);
        if o.fx then x0, x1 = x1, x0; cul, cur = cur, cul; cbl, cbr = cbr, cbl; end
        if o.fy then y0, y1 = y1, y0; cul, cbl = cbl, cul; cur, cbr = cbr, cur; end
        dl:AddRectFilledMultiColor({ x0, y0 }, { x1, y1 }, cul, cur, cbr, cbl);
    end
    local k = o.k or h / 26;
    local bx0, bx1 = x - 1, x - 1 + math.max(3, math.floor(4 * k));   -- bar left / right (sits on the left edge)
    local yt, yb, ye = y + 3 * k, y + h - 6 * k, y + h;               -- bar top, bar bottom, tile bottom
    local foot = { { bx0, yb }, { bx1, yb - 3 * k }, { bx1 + 11 * k, ye - 1 }, { bx1 + 5 * k, ye + 1 } };
    local function quad(q, c, grow)
        local g = grow or 0;
        local a1, a2 = P(q[1][1] - g, q[1][2]);
        local b1, b2 = P(q[2][1] + g, q[2][2] - g);
        local c1, c2 = P(q[3][1] + g, q[3][2]);
        local d1, d2 = P(q[4][1], q[4][2] + g);
        if (o.fx and true or false) ~= (o.fy and true or false) then   -- one mirror flips the winding: keep it clockwise
            a1, a2, b1, b2, c1, c2, d1, d2 = d1, d2, c1, c2, b1, b2, a1, a2;
        end
        pcall(function() dl:AddQuadFilled({ a1, a2 }, { b1, b2 }, { c1, c2 }, { d1, d2 }, c); end);
    end
    if not o.bare then                                              -- faint backing, strongest at the corner
        rect(x, y, x + w, y + h, col(0.55, 0.30, 0.95, 0.05), col(0.55, 0.30, 0.95, 0),
            col(0.55, 0.30, 0.95, 0.05), col(0.60, 0.35, 1.0, 0.15));
    end
    -- glow behind the shape
    for _, gp in ipairs({ { 4, 0.05 }, { 2, 0.10 } }) do
        rect(bx0 - gp[1], yt + 4 * k, bx1 + gp[1], yb, col(0.6, 0.3, 1, 0), col(0.6, 0.3, 1, 0),
            col(0.7, 0.4, 1, gp[2]), col(0.7, 0.4, 1, gp[2]));
        quad(foot, col(0.75, 0.45, 1, gp[2]), gp[1]);
    end
    local gx, gy = P(bx1 + 4 * k, ye - 2 * k);
    dl:AddCircleFilled({ gx, gy }, 6 * k, col(0.75, 0.45, 1, 0.06));
    -- the bar (dark violet at the top -> bright at the bottom) and the foot
    rect(bx0, yt, bx1, yb, col(0.40, 0.18, 0.75, 0.0), col(0.40, 0.18, 0.75, 0.0),
        col(0.80, 0.52, 1.0, 1.0), col(0.70, 0.42, 1.0, 1.0));
    quad(foot, col(0.82, 0.56, 1.0, 1.0));
    -- glossy highlight down the inner edge and along the foot
    rect(bx1 - 1.5, y + h * 0.35, bx1 - 0.5, yb - 2 * k, col(1, 0.9, 1, 0), col(1, 0.9, 1, 0),
        col(1, 0.92, 1, 0.9), col(1, 0.92, 1, 0.9));
    local l1, l2 = P(bx1 - 1, yb - 2.5 * k);
    local m1, m2 = P(bx1 + 8 * k, ye - 1.5);
    dl:AddLine({ l1, l2 }, { m1, m2 }, col(1, 0.94, 1, 0.85), 1.2);
    -- thin line along the bottom, fading to the right
    rect(bx1 + 8 * k, ye - 1, x + w, ye, col(0.75, 0.45, 1, 0.9), col(0.6, 0.3, 1, 0.0),
        col(0.6, 0.3, 1, 0.0), col(0.75, 0.45, 1, 0.9));
end

-- the same on the item just drawn (a button)
function actions.neon_item()
    local x0, y0 = imgui.GetItemRectMin();
    local x1, y1 = imgui.GetItemRectMax();
    actions.neon_corner(imgui.GetWindowDrawList(), x0, y0, x1 - x0, y1 - y0);
end

-- the selected job is white in a soft periwinkle pill; hover = a faint backing and brighter letters. Returns clicked.
function actions.job_text(i, abbr, w, h)
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton('##jt' .. abbr, { w, h });
    local hov, held = imgui.IsItemHovered(), imgui.IsItemActive();
    local sel = i == ui.job;
    local dl = imgui.GetWindowDrawList();
    if sel then
        actions.neon_corner(dl, x, y, w, h);
    elseif hov then
        dl:AddRectFilled({ x, y }, { x + w, y + h }, u32({ 1, 1, 1, held and 0.10 or 0.06 }), 6);
    end
    local tw, lh = text_w(abbr), imgui.GetTextLineHeight();
    local tx, ty = x + (w - tw) / 2, y + (h - lh) / 2;
    local t = actions.fx_time();
    for k = 1, #abbr do
        local ch = abbr:sub(k, k);
        local cx = tx + text_w(abbr:sub(1, k - 1));
        local col;
        if sel then
            col = { 1, 1, 1, 1 };
        else
            col = hov and { 1, 1, 1, 1 } or { 0.92, 0.91, 0.96, 1 };     -- the job names in white (the chosen one in its pill)
        end
        dl:AddText({ cx, ty }, u32(col), ch);
    end
    return clicked;
end

actions.SHOW_DW = false;   -- the Dual Wield control in the settings bar (off for now)

-- "Swap ammo" for a job: your choice, or the default (off for RNG / COR: a stat ammo knocks the bow / gun off)
actions.AMMO_OFF_DEFAULT = { RNG = true, COR = true };
-- "Swap weapons" for a job: on unless you switched it off
function actions.weapon_swap(abbr)
    local v = (s.weapon_swap or {})[abbr or ''];
    if v == nil then return true; end
    return v and true or false;
end

function actions.ammo_swap(abbr)
    local v = (s.ammo_swap or {})[abbr or ''];
    if v == nil then return not actions.AMMO_OFF_DEFAULT[abbr or '']; end
    return v and true or false;
end


-- The width of "MACROS  Book < n >  Page < n >"
function actions.macro_w()
    local big = actions.push_kind('b');
    local BW, NW = 28, 34;
    local w = text_w('MACROS') + text_w('Book') + text_w('Page') + 2 * (12 + 6 + BW + 4 + NW + 4 + BW);
    if big then imgui.PopFont(); end
    return w;
end

-- "MACROS  Book < n >  Page < n >" in the settings bar, starting at px and centred on cy: the job's macro book (1-40)
-- and page (1-10); '-' = off. Changing them for the job you are on switches the macros right away.
function actions.draw_macro_ctrl(px, cy)
    local abbr = JOBS[ui.job];
    if abbr == nil then return; end
    s.macros = s.macros or {};
    local m = s.macros[abbr] or {};
    local book, page = tonumber(m.book) or 0, tonumber(m.page) or 0;
    local big = actions.push_kind('b');                     -- a bit bigger: the Bahnschrift size
    local BW, NW = 28, 34;                                  -- arrow button / number box widths
    local fh = imgui.GetFrameHeight() + 4;
    imgui.SetCursorScreenPos({ px, cy - fh / 2 });
    imgui.BeginGroup();
    local function label(txt, c)                            -- text centred on the buttons' height, so all sit in line
        imgui.Dummy({ text_w(txt), fh });
        local x0, y0 = imgui.GetItemRectMin();
        imgui.GetWindowDrawList():AddText({ x0, y0 + (fh - imgui.GetTextLineHeight()) / 2 }, u32(c), txt);
    end
    label('MACROS', C.gold);
    if imgui.IsItemHovered() then
        imgui.SetTooltip('Your ' .. abbr .. ' macro book and page: switched to automatically when you change to ' .. abbr ..
            '\n(also by your exported LuAshitacast / GearSwap file).  - = off');
    end
    local function stepper(name, v, hi, id)
        imgui.SameLine(0, 12);
        label(name, { 0.86, 0.84, 0.94, 1 });
        imgui.SameLine(0, 6);
        local d = actions.stepper('##' .. id, v > 0 and tostring(v) or '-', { w = NW, h = fh, can_dn = v > 0, can_up = v < hi,
            accent = v > 0 and { 1, 1, 1, 1 } or { 0.80, 0.78, 0.88, 1 } });
        if d ~= 0 then v = math.max(0, math.min(hi, v + d)); end
        return v;
    end
    local nb = stepper('Book', book, 40, 'ygo_mbook');
    local np = stepper('Page', page, 10, 'ygo_mpage');
    imgui.EndGroup();
    if big then imgui.PopFont(); end
    if nb ~= book or np ~= page then
        s.macros[abbr] = { book = nb, page = np };
        settings.save();
        if ui.job == main_job() then pcall(actions.apply_macros, ui.job); end
    end
end

-- Window scale: the steps, the current factor, and a size scaled by it
actions.SCALES = { 0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9, 2.0, 2.25, 2.5, 2.75, 3.0 };
-- The biggest Window scale whose window (at least 1120 x 600 at 100%) still fits on the screen
actions.FIT = { t = -9, w = 0, h = 0 };
function actions.screen_wh()
    local F = actions.FIT;
    if os.clock() - F.t >= 1 then
        F.t = os.clock();
        pcall(function() local io = imgui.GetIO(); F.w, F.h = tonumber(io.DisplaySize.x) or 0, tonumber(io.DisplaySize.y) or 0; end);
    end
    return F.w, F.h;
end
-- The biggest scale at which a window of at least mw x mh (at 100%) fits on the screen
function actions.fit_scale(mw, mh)
    local w, h = actions.screen_wh();
    if w < 320 or h < 240 then return 1.5; end
    local k = actions.res_k();
    return math.max(1.0, math.min(3.0, (w * 0.98) / (mw * k), (h * 0.95) / (mh * k)));
end
-- Big screen layout (2 card columns): on by itself above the scale the normal layout fits
actions.NORMAL_W, actions.NORMAL_H, actions.BIG_W, actions.BIG_H = 1120, 600, 740, 400;
function actions.max_scale()
    return math.max(actions.fit_scale(actions.NORMAL_W, actions.NORMAL_H), actions.fit_scale(actions.BIG_W, actions.BIG_H));
end
function actions.big()
    return (tonumber(s.ui_scale) or 1.0) > actions.fit_scale(actions.NORMAL_W, actions.NORMAL_H) + 0.001;
end
function actions.min_wh()
    if actions.big() then return actions.BIG_W, actions.BIG_H; end
    return actions.NORMAL_W, actions.NORMAL_H;
end
function actions.user_scale()                                        -- (the player's own Window scale: 80 - 300 %, never past the screen)
    local v = tonumber(s.ui_scale) or 1.0;
    local top = actions.max_scale();
    if v < 0.8 then v = 0.8; elseif v > top then v = top; end
    return v;
end
-- One step bigger (dir = 1) or smaller (dir = -1); returns false at the end
function actions.scale_step(dir)
    local v = actions.user_scale();
    local idx = nil;
    for i, sc in ipairs(actions.SCALES) do if sc <= v + 0.001 then idx = i; end end
    idx = idx or 1;
    if dir < 0 and math.abs(actions.SCALES[idx] - v) < 0.001 then idx = idx - 1; elseif dir > 0 then idx = idx + 1; end
    local nv = actions.SCALES[idx];
    if nv == nil or (dir > 0 and nv > actions.max_scale() + 0.001) then return false; end
    s.ui_scale = nv;
    pcall(settings.save);
    return true;
end
-- Follow the resolution: VanaCore's interface size (vana.ui.screen) against the one first seen - at 1440p after
-- 1080p everything is 1.33x, so the window looks the same on screen. The first time only notes the size: a look
-- already set stays as it is. Window scale stays the player's own, on top. (s.res_follow = false: off)
actions.RES = { t = -9, k = 1, w = 0, h = 0 };
function actions.res_k()
    local R = actions.RES;
    if os.clock() - R.t < 0.5 then return R.k; end
    R.t = os.clock();
    local w, h = 0, 0;
    pcall(function() local a, b = vana.ui.screen(); w, h = tonumber(a) or 0, tonumber(b) or 0; end);
    if w < 320 or h < 240 then                                       -- (plain Ashita: the game's screen size from ImGui)
        pcall(function() local d = imgui.GetIO().DisplaySize; w, h = tonumber(d.x) or 0, tonumber(d.y) or 0; end);
    end
    if w < 320 or h < 240 then return R.k; end
    R.w, R.h = w, h;
    if (tonumber(s.res_h) or 0) < 240 then s.res_w, s.res_h = math.floor(w), math.floor(h); pcall(settings.save); end
    if s.res_follow == false then R.k = 1; return 1; end
    R.k = math.max(0.5, math.min(3, h / s.res_h));
    return R.k;
end
function actions.scale() return actions.user_scale() * actions.res_k(); end
function actions.res_place(name)                                     -- (before a window's Begin: when the resolution changed, its place moves
    local R = actions.RES;                                           --  in proportion and its size by the same amount - once)
    R.win = R.win or {};
    local W = R.win[name];
    if not W then                                                    -- (the first frame: where it was last time, and at which resolution - saved)
        local px = 'rw_' .. name .. '_';
        if tonumber(s[px .. 'sh']) then
            W = { x = tonumber(s[px .. 'x']) or 0, y = tonumber(s[px .. 'y']) or 0, w = tonumber(s[px .. 'w']), h = tonumber(s[px .. 'h']),
                  sw = tonumber(s[px .. 'sw']), sh = tonumber(s[px .. 'sh']) };
            R.win[name] = W;
        end
    end
    if not W or not W.sw or R.w < 320 then return; end
    if math.abs(W.sw - R.w) <= 2 and math.abs(W.sh - R.h) <= 2 then return; end
    if s.res_follow == false then return; end
    local kx, ky = R.w / W.sw, R.h / W.sh;
    imgui.SetNextWindowPos({ math.floor(W.x * kx), math.floor(W.y * ky) }, ImGuiCond_Always);
    if W.w and W.h then imgui.SetNextWindowSize({ math.floor(W.w * ky), math.floor(W.h * ky) }, ImGuiCond_Always); end
    W.sw, W.sh = R.w, R.h;
end
function actions.res_note(name, sized)                               -- (inside the window: where it is now, at this resolution)
    local R = actions.RES;
    if R.w < 320 then return; end
    R.win = R.win or {};
    local W = R.win[name] or {};
    R.win[name] = W;
    local x, y = imgui.GetWindowPos();
    if type(x) == 'table' then x, y = x.x or x[1], x.y or x[2]; end
    local w, h = imgui.GetWindowSize();
    if type(w) == 'table' then w, h = w.x or w[1], w.y or w[2]; end
    W.x, W.y = tonumber(x) or 0, tonumber(y) or 0;
    if sized then W.w, W.h = tonumber(w), tonumber(h); end
    if not W.sw then W.sw, W.sh = R.w, R.h; end
    local px = 'rw_' .. name .. '_';                                 -- (kept in the settings, once it settles: next time, at another resolution, it follows)
    local sig = string.format('%d,%d,%s,%s,%d,%d', W.x, W.y, tostring(W.w and math.floor(W.w)), tostring(W.h and math.floor(W.h)), W.sw, W.sh);
    if W.sig ~= sig then W.sig, W.sigt = sig, os.clock(); elseif not W.saved_sig or W.saved_sig ~= sig then
        if os.clock() - (W.sigt or 0) > 2 and not imgui.IsMouseDown(0) then
            s[px .. 'x'], s[px .. 'y'], s[px .. 'sw'], s[px .. 'sh'] = math.floor(W.x), math.floor(W.y), W.sw, W.sh;
            if W.w and W.h then s[px .. 'w'], s[px .. 'h'] = math.floor(W.w), math.floor(W.h); end
            W.saved_sig = sig;
            pcall(settings.save);
        end
    end
end
function actions.sc(n) return math.floor(n * actions.scale() + 0.5); end

-- The look (Yuna Neon, YunaUI's style): near-black violet panels, the HP / MP bars' pink and violet, the AvantGarde
-- font and a glowing edge with a light running round it
function actions.neon_palette()
    return {
        bg = { 0.080, 0.070, 0.066, 0.92 }, side = { 0.028, 0.023, 0.020, 0.72 }, card = { 0.028, 0.023, 0.020, 0.72 },
        frame = { 1.000, 1.000, 1.000, 0.07 }, frame_hi = { 1.000, 1.000, 1.000, 0.12 },
        border = { 1.000, 1.000, 1.000, 0.08 }, line = { 1.000, 1.000, 1.000, 0.07 },
        gold = { 1.000, 0.760, 0.340, 1.00 }, gold_dim = { 1.000, 0.880, 0.620, 0.85 }, gold_bg = { 1.000, 0.760, 0.340, 0.95 },
        text = { 0.960, 0.950, 0.930, 1.00 }, muted = { 0.640, 0.610, 0.580, 1.00 }, aug = { 1.000, 0.560, 0.780, 1.00 },
        wave2 = { 1.000, 0.900, 0.620, 1.00 }, popup = { 0.095, 0.080, 0.070, 0.97 }, round = 12,
        edge1 = { 1.000, 0.360, 0.620 }, edge2 = { 0.620, 0.400, 1.000 }, fx = 'neon',
    };
end
-- Puts the look into C (everything reads C as it draws) and switches to AvantGarde
function actions.apply_theme()
    for k, v in pairs(actions.neon_palette()) do
        C[k] = (type(v) == 'table') and { v[1], v[2], v[3], v[4] } or v;
    end
    local adv = ui.fonts_adv;
    if adv and adv[17] then                                          -- AvantGarde for everything (as YunaUI)
        ui.font, ui.fonts, ui.fonts_b, ui.fonts_sb = adv[17], adv, adv, adv;
        ui.font_k = actions.ADV_K;
    end
    ui.theme_applied = 'neon';
end
-- AvantGarde from fonts\ (the font YunaUI uses), at every Window scale size
actions.ADV_K = 0.72;
function actions.load_adventor(base)
    ui.fonts_adv = {};
    local file = nil;
    for _, n in ipairs({ 'texgyreadventor-regular.otf', 'TeXGyreAdventor-Regular.otf' }) do
        local f = io.open(addon.path .. '\\fonts\\' .. n, 'rb');
        if f then f:close(); file = addon.path .. '\\fonts\\' .. n; break; end
    end
    if file == nil then return; end
    local sizes = { 17 };
    if base == nil or base.LegacySize == nil then
        for _, sc in ipairs(actions.SCALES) do table.insert(sizes, math.floor(17 * sc + 0.5)); end
    end
    for _, sz in ipairs(sizes) do                                   -- (AvantGarde is a bigger face: loaded smaller, so its
        if ui.fonts_adv[sz] == nil then                              --  text is the same size as Classic's Segoe UI)
            local ok, f = pcall(imgui.AddFontFromFileTTF, file, math.floor(sz * actions.ADV_K + 0.5));
            if ok and f then ui.fonts_adv[sz] = f; end
        end
    end
end
-- The letters' colour wave: u 0..1 between the accent and the look's second colour
function actions.wave(u)
    local a, b = C.gold, C.wave2 or { 0.55, 0.88, 1.0 };
    return { a[1] + (b[1] - a[1]) * u, a[2] + (b[2] - a[2]) * u, a[3] + (b[3] - a[3]) * u, 1 };
end
-- One window corner: (cx, cy) the corner, sx / sy = +1 or -1 pointing into the window; arms lx along the top /
-- bottom edge and ly along the side, t thick, joined by a 45-degree cut; bright at the corner, fading along the arms
function actions.frame_corner(dl, cx, cy, sx, sy, lx, ly, t)
    local function col(r, g, b, al) return u32({ r, g, b, al }); end
    local c = 0;                                                     -- a square corner (no cut: no dark notch outside it)
    local function arm(nx0, ny0, nx1, ny1, horiz, near, far)       -- a rect whose 'near' end is at (nx0, ny0)'s side
        local x0, x1, y0, y1 = math.min(nx0, nx1), math.max(nx0, nx1), math.min(ny0, ny1), math.max(ny0, ny1);
        local ul, ur, br, bl;
        if horiz then
            local left_near = nx0 <= nx1;
            ul = left_near and near or far; bl = ul; ur = left_near and far or near; br = ur;
        else
            local top_near = ny0 <= ny1;
            ul = top_near and near or far; ur = ul; bl = top_near and far or near; br = bl;
        end
        dl:AddRectFilledMultiColor({ x0, y0 }, { x1, y1 }, ul, ur, br, bl);
    end
    local function poly(pts, colr)                                   -- a convex quad, wound the way ImGui wants it
        local a = 0;
        for k = 1, 4 do
            local p1, p2 = pts[k], pts[k % 4 + 1];
            a = a + p1[1] * p2[2] - p2[1] * p1[2];
        end
        if a < 0 then pts = { pts[4], pts[3], pts[2], pts[1] }; end
        pcall(function() dl:AddQuadFilled(pts[1], pts[2], pts[3], pts[4], colr); end);
    end
    local function shape(g, near, far)                               -- the two arms + the cut, grown by g for the glow
        arm(cx + sx * c, cy - sy * g, cx + sx * lx, cy + sy * (t + g), true, near, far);
        arm(cx - sx * g, cy + sy * c, cx + sx * (t + g), cy + sy * ly, false, near, far);
        if c > 0 then
            poly({ { cx - sx * g, cy + sy * c }, { cx + sx * c, cy - sy * g },
                   { cx + sx * c, cy + sy * (t + g) }, { cx + sx * (t + g), cy + sy * c } }, near);
        end
    end
    shape(3, col(0.70, 0.40, 1.0, 0.07), col(0.6, 0.3, 1, 0));      -- glow
    shape(0, col(0.85, 0.62, 1.0, 1.0), col(0.55, 0.30, 1.0, 0));   -- the frame
    -- a fine bright line on the outer edge, near the corner
    if c > 0 then dl:AddLine({ cx, cy + sy * c }, { cx + sx * c, cy }, col(1, 0.92, 1, 0.9), 1); end
    arm(cx + sx * c, cy, cx + sx * lx * 0.5, cy + sy * 1, true, col(1, 0.92, 1, 0.7), col(1, 0.92, 1, 0));
    arm(cx, cy + sy * c, cx + sx * 1, cy + sy * ly * 0.5, false, col(1, 0.92, 1, 0.7), col(1, 0.92, 1, 0));
end

-- The set header's card (the /yui panel's first card): dark glass, a faint gold wash (more at the top), a gold edge,
-- a soft light sweeping across every 6 s. Its height is last frame's, so it is drawn before what sits on it.
actions.BIS_COL = { 1.00, 0.60, 0.20 };                            -- (the Best in Slot view's orange)
-- 1 right after you switch the Best in Slot view on or off, fading to 0 in 0.6 s
function actions.bis_flash()
    local t = ui.bis_t;
    if not t then return 0; end
    return math.max(0, 1 - (os.clock() - t) / 0.6);
end
function actions.hero_begin()
    imgui.Dummy({ 1, 2 });
    local x, y = imgui.GetCursorScreenPos();
    local w = imgui.GetContentRegionAvail();
    if type(w) == 'table' then w = w.x or w[1]; end
    w = (tonumber(w) or 600) - 2;
    ui.hero = { x = x, y = y };
    imgui.SetCursorScreenPos({ x + 14, y + 12 });                    -- (the header sits inside the card)
    imgui.Indent(14);
    local h = ui.hero_h;
    if not h or h <= 0 then return; end
    local dl, g = imgui.GetWindowDrawList(), ui.show_bis and actions.BIS_COL or C.gold;
    local x1, y1, x2, y2, r = x, y, x + w, y + h, 16;
    local fl = actions.bis_flash();
    local mx, my = imgui.GetMousePos();
    if type(mx) == 'table' then mx, my = mx.x or mx[1], mx.y or mx[2]; end
    local hov = mx and mx >= x1 and mx <= x2 and my >= y1 and my <= y2;
    dl:AddRectFilled({ x1, y1 }, { x2, y2 }, u32({ 0.045, 0.036, 0.030, 0.70 }), r);
    dl:AddRectFilled({ x1, y1 }, { x2, y2 }, u32({ g[1], g[2], g[3], (ui.show_bis and 0.13 or 0.08) + 0.25 * fl }), r);
    dl:AddRectFilled({ x1, y1 }, { x2, y1 + math.min(90, h * 0.45) }, u32({ g[1], g[2], g[3], 0.04 }), r);
    local ph = ui.show_bis and ((os.clock() % 2.5) / 1.1) or ((os.clock() % 6) / 1.1);
    if ph < 1 then
        local bw = 70;
        local sx = x1 - bw * 2 + (x2 - x1 + bw * 3) * ph;
        if pcall(function() dl:PushClipRect({ x1 + 2, y1 + 2 }, { x2 - 2, y2 - 2 }, true); end) then
            pcall(function() dl:AddQuadFilled({ sx + bw, y1 }, { sx + bw * 2, y1 }, { sx + bw, y2 }, { sx, y2 }, u32({ 1, 1, 1, 0.05 * math.sin(ph * math.pi) })); end);
            dl:PopClipRect();
        end
    end
    dl:AddRect({ x1, y1 }, { x2, y2 }, u32({ g[1], g[2], g[3], (hov or ui.show_bis) and 0.90 or 0.55 }), r, (ImDrawFlags_RoundCornersAll or ImDrawCornerFlags_All or 15), ui.show_bis and 1.6 or 1);
    dl:AddLine({ x1 + r, y1 + 0.5 }, { x2 - r, y1 + 0.5 }, u32({ 1, 0.95, 0.85, 0.50 }), 1);
end
function actions.hero_end()
    local hz = ui.hero;
    if not hz then return; end
    imgui.Unindent(14);
    local _, y = imgui.GetCursorScreenPos();
    ui.hero_h = (y - hz.y) + 6;
    imgui.Dummy({ 1, 6 });
end
-- A child window drawn as one of the panel's glass cards: the hairline edge and the top light
function actions.glass_edge()
    local dl = imgui.GetWindowDrawList();
    local x, y = imgui.GetWindowPos();
    local w, h = imgui.GetWindowSize();
    if type(x) == 'table' then x, y = x.x or x[1], x.y or x[2]; end
    if type(w) == 'table' then w, h = w.x or w[1], w.y or w[2]; end
    pcall(function() dl:PushClipRect({ x, y }, { x + w, y + h }, true); end);
    dl:AddRect({ x + 0.5, y + 0.5 }, { x + w - 0.5, y + h - 0.5 }, u32({ 1, 1, 1, 0.07 }), 16);   -- (a soft edge)
    dl:AddLine({ x + 16, y + 1 }, { x + w - 16, y + 1 }, u32({ 1, 1, 1, 0.11 }), 1);
    pcall(function() dl:PopClipRect(); end);
end
-- The window frame: a neon corner on each of the 4 corners, nothing else (no outline)
function actions.fx_frame()
    if C.fx == nil then return; end
    local dl = imgui.GetWindowDrawList();
    local x, y = imgui.GetWindowPos();
    local w, h = imgui.GetWindowSize();
    if type(x) == 'table' then x, y = x.x or x[1], x.y or x[2]; end
    if type(w) == 'table' then w, h = w.x or w[1], w.y or w[2]; end
    local r = C.round or 12;
    local wash = math.min(110, h * 0.25);
    local a0, a1 = u32({ C.gold[1], C.gold[2], C.gold[3], 0.06 }), u32({ C.gold[1], C.gold[2], C.gold[3], 0 });
    -- (no gold wash at the top: its sides, set in from the round corners, showed as lines down both edges)
    dl:AddLine({ x + r, y + 1 }, { x + w - r, y + 1 }, u32({ 1, 0.95, 1, 0.22 }), 1);
end
-- "Window scale  < 100% >" (bottom bar): smaller / bigger text and window parts, saved
function actions.draw_scale_control()
    local v = actions.user_scale();                                  -- (the player's own; Follow the resolution comes on top)
    if not actions.big() then
        imgui.AlignTextToFramePadding();
        imgui.TextColored(C.muted, 'Window scale');
        imgui.SameLine(0, 10);
    end
    local top = actions.max_scale();
    local d, over = actions.stepper('##ygo_scale', string.format('%d%%', math.floor(v * 100 + 0.5)),
        { w = text_w('300%') + actions.sc(14), h = actions.sc(26), can_dn = v > 0.81, can_up = v < top - 0.001 });
    if d ~= 0 then actions.scale_step(d); end
    if over then
        imgui.SetTooltip(string.format('Window scale: smaller / bigger - up to %d%% on your screen\n'
            .. 'Past %d%% the window switches to the Big screen layout (2 card columns) so it still fits.\n'
            .. '(also: Ctrl + mouse wheel, or /ygo scale 200)',
            math.floor(top * 100 + 0.5), math.floor(actions.fit_scale(actions.NORMAL_W, actions.NORMAL_H) * 100 + 0.5)));
    end
end
-- LEVEL  < 75 >  (set header): preview the set at a lower level; your own level = off. Shift + click: 10 levels.
function actions.level_ctrl_w()
    return text_w('LEVEL') + 8 + actions.stepper_w(text_w('75') + actions.sc(16), actions.sc(26));
end
function actions.draw_level_ctrl()
    local full, top = job_level(ui.job), actions.max_level();
    local cur = actions.preview_level() or full;
    local function set(v)
        v = math.max(1, math.min(top, v));
        if v == full then ui.preview_lv = nil; else ui.preview_lv, ui.preview_job = v, ui.job; end
        ui.dirty = true;
    end
    local step = 1;
    pcall(function() if imgui.GetIO().KeyShift then step = 10; end end);
    local tip = 'Preview this set at a lower level: what the level sync gear in your\n'
        .. 'export puts on when you are synced (or leveling) to that level.\n'
        .. 'Picks you make while previewing count at that level and below.\n'
        .. 'Higher than your level: what your file wears as you level up (no new export needed).\n'
        .. 'Shift + click: 10 levels.   Back to your level (' .. full .. ') = normal view.';
    imgui.BeginGroup();
    imgui.AlignTextToFramePadding();
    imgui.TextColored(actions.preview_level() and C.aug or C.muted, 'LEVEL');
    if imgui.IsItemHovered() then imgui.SetTooltip(tip); end
    imgui.SameLine(0, 8);
    local d, over = actions.stepper('##ygo_lv', tostring(cur), { w = text_w('75') + actions.sc(16), h = actions.sc(26),
        can_dn = cur > 1, can_up = cur < top, accent = actions.preview_level() and C.aug or C.text });
    if d ~= 0 then set(cur + d * step); end
    if over then imgui.SetTooltip(tip); end
    imgui.EndGroup();
end
-- Ctrl + mouse wheel over the window: bigger / smaller
function actions.scale_wheel()
    local io = imgui.GetIO();
    if not io.KeyCtrl then return; end
    local wheel = tonumber(io.MouseWheel) or 0;
    if wheel == 0 then return; end
    if not imgui.IsWindowHovered(3) then return; end                 -- (3 = this window or any part inside it)
    actions.scale_step(wheel > 0 and 1 or -1);
end

-- Push the font for the whole window: newer ImGui (fonts with LegacySize) wants a size, older ones don't
function actions.push_font()
    if ui.theme_applied ~= 'neon' then pcall(actions.apply_theme); end
    local f = ui.font;
    if f == nil then return false; end
    local size = math.floor(17 * actions.scale() + 0.5);
    local ok = false;
    if f.LegacySize ~= nil then ok = pcall(imgui.PushFont, f, size * (ui.font_k or 1));   -- newer ImGui: any size
    else ok = pcall(imgui.PushFont, (ui.fonts or {})[size] or f); end         -- older: the size loaded at start
    return ok;
end

----------------------------------------------------------------------------------------------------
-- Tools: BAG CHECK window
----------------------------------------------------------------------------------------------------
-- Every piece your sets use that is in a bag you can't equip from (Mog Safe, Storage, Locker, Satchel, Sack, Case).
-- all = every job you have levels in, else the job open in the window.
function actions.bag_check(all)
    if #owned == 0 then scan(); end
    local jobs = {};
    if all then
        for j = 1, #JOBS do if job_level(j) > 0 then table.insert(jobs, j); end end
    else
        jobs = { ui.job };
    end
    local found, order = {}, {};
    for _, j in ipairs(jobs) do
        for _, desc in ipairs(actions.export_sets(j)) do
            if not desc.lockstyle and not desc.dwpair and not desc.info then
                local ok, assign = pcall(optimize, j, desc, ui.pins[JOBS[j] .. '|' .. desc.id] or {});
                if ok and type(assign) == 'table' then
                    for _, c in pairs(assign) do
                        local where = c.item and c.item.where;
                        if where and not EQUIP_BAGS[where] then
                            local k = c.item.name .. '|' .. where;
                            local f = found[k];
                            if f == nil then
                                f = { name = c.item.name, where = where, sets = {}, seen = {} };
                                found[k] = f;
                                table.insert(order, f);
                            end
                            local lbl = JOBS[j] .. ' ' .. desc.label;
                            if not f.seen[lbl] then f.seen[lbl] = true; table.insert(f.sets, lbl); end
                        end
                    end
                end
            end
        end
    end
    table.sort(order, function(a, b)
        if a.where ~= b.where then return a.where < b.where; end
        return a.name < b.name;
    end);
    ui.bag = { list = order, all = all, job = ui.job, time = os.date('%H:%M:%S') };
end

function actions.draw_bagcheck()
    if not ui.bag_open then return; end
    imgui.SetNextWindowSize({ 600, 460 }, ImGuiCond_FirstUseEver);
    local open = { true };
    if imgui.Begin('Bag check##ygo_bag', open, ImGuiWindowFlags_NoCollapse) then
        imgui.TextColored(C.muted, 'Gear your sets use that is in a bag you can\'t equip from. Move it to your inventory or a wardrobe.');
        imgui.Spacing();
        if imgui.Button('Check ' .. JOBS[ui.job] .. '##ygo_bc1', { btn_w('Check ' .. JOBS[ui.job]), 28 }) then actions.bag_check(false); end
        imgui.SameLine();
        if imgui.Button('Check all jobs##ygo_bc2', { btn_w('Check all jobs'), 28 }) then actions.bag_check(true); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Every job you have levels in (takes a moment)'); end
        imgui.Spacing();
        local b = ui.bag;
        if b == nil then
            imgui.TextColored(C.muted, 'Press a button to check.');
        elseif #b.list == 0 then
            imgui.TextColored(C.green, 'All good: every piece your sets use is in your inventory or a wardrobe.');
            imgui.TextColored(C.muted, string.format('(%s, checked %s)', b.all and 'all jobs' or JOBS[b.job], b.time));
        else
            imgui.TextColored(C.text, string.format('%d piece%s to move', #b.list, #b.list == 1 and '' or 's'));
            imgui.SameLine(0, 10);
            imgui.TextColored(C.muted, string.format('(%s, checked %s)', b.all and 'all jobs' or JOBS[b.job], b.time));
            imgui.Separator();
            if imgui.BeginChild('ygo_bag_list', { 0, 0 }, false) then
                local last = nil;
                for _, f in ipairs(b.list) do
                    if f.where ~= last then
                        last = f.where;
                        imgui.Spacing();
                        imgui.TextColored(C.red, 'In ' .. f.where);
                    end
                    imgui.SetCursorPosX(imgui.GetCursorPosX() + 14);
                    imgui.TextColored(C.text, f.name);
                    imgui.SameLine(0, 12);
                    local used = f.sets[1] .. (#f.sets > 1 and string.format('  +%d more', #f.sets - 1) or '');
                    imgui.TextColored(C.muted, 'used by ' .. used);
                    if imgui.IsItemHovered() and #f.sets > 1 then
                        imgui.SetTooltip((table.concat(f.sets, '\n'):gsub('%%', '%%%%')));
                    end
                end
            end
            imgui.EndChild();
        end
    end
    imgui.End();
    if not open[1] then ui.bag_open = false; end
end

-- Tool windows (drawn even while the main window is closed)
function actions.draw_tools()
    actions.draw_bagcheck();
end

-- Minimise: close the window, keep only the floating logo
function actions.minimise()
    s.mini_logo = true;
    settings.save();
    ui.open[1] = false;
end

-- Reopen from the logo
function actions.restore()
    s.mini_logo = false;
    settings.save();
    ui.open[1] = true;
    if #owned == 0 then scan(); end
end

-- The floating logo while minimised: no background or border; click = reopen, drag = move, the corner = resize
-- (40 - 320 px, size and place remembered by ImGui); the blood drips and the hover slash play on it too.
function actions.draw_mini_logo()
    local tex = logo_texture('logo.png') or logo_texture('ygo.png');
    if tex == nil then return; end
    imgui.SetNextWindowSize({ 96, 96 }, ImGuiCond_FirstUseEver);
    imgui.SetNextWindowSizeConstraints({ 40, 40 }, { 320, 320 });
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { 0, 0 });
    imgui.PushStyleVar(ImGuiStyleVar_WindowBorderSize, 0);
    -- no resize triangle or edge lines (the corner still resizes: the mouse cursor shows the resize arrow there)
    imgui.PushStyleColor(ImGuiCol_ResizeGrip, { 0, 0, 0, 0 });
    imgui.PushStyleColor(ImGuiCol_ResizeGripHovered, { 0, 0, 0, 0 });
    imgui.PushStyleColor(ImGuiCol_ResizeGripActive, { 0, 0, 0, 0 });
    imgui.PushStyleColor(ImGuiCol_SeparatorHovered, { 0, 0, 0, 0 });   -- no line on the edges while resizing
    imgui.PushStyleColor(ImGuiCol_SeparatorActive, { 0, 0, 0, 0 });
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoBackground, ImGuiWindowFlags_NoScrollbar,
        ImGuiWindowFlags_NoScrollWithMouse, ImGuiWindowFlags_NoCollapse);
    ui.mini_open = ui.mini_open or { true };            -- a real open flag: with nil some ImGui builds drop the flags
    ui.mini_open[1] = true;
    if imgui.Begin('YunaGearOpt##mini', ui.mini_open, flags) then
        local w, h = imgui.GetWindowWidth(), imgui.GetWindowHeight();
        local sz = math.floor(math.min(w, h));
        local x, y = imgui.GetCursorScreenPos();
        local clicked = imgui.InvisibleButton('##mini_logo', { sz, sz });
        local hov = imgui.IsItemHovered();
        -- dragging the logo moves the little window
        if imgui.IsItemActive() and imgui.IsMouseDragging(0) then
            local dx, dy = imgui.GetMouseDragDelta(0);
            if type(dx) == 'table' then dx, dy = dx.x or dx[1], dx.y or dx[2]; end
            if (dx or 0) ~= 0 or (dy or 0) ~= 0 then
                local wx, wy = imgui.GetWindowPos();
                if type(wx) == 'table' then wx, wy = wx.x or wx[1], wx.y or wx[2]; end
                pcall(imgui.SetWindowPos, { wx + dx, wy + dy });
                pcall(imgui.ResetMouseDragDelta, 0);
                ui.mini_dragged = true;
            end
        end
        local dl = imgui.GetWindowDrawList();
        dl:AddImage(tex.ptr, { x, y }, { x + sz, y + sz });
        pcall(actions.fx_blood, dl, x, y, sz, sz);
        local now = actions.fx_time();
        if hov and not ui.mini_hov and now - (ui.slash_last or -9) > 1.0 then ui.slash_t, ui.slash_last = now, now; end
        ui.mini_hov = hov;
        pcall(actions.fx_slash, dl, x, y, sz, sz);
        if hov and not ui.mini_dragged then
            imgui.SetTooltip('YunaGearOpt ' .. tostring(addon.version) .. '\nClick to open  |  drag to move  |  drag the corner to resize');
        end
        if clicked and not ui.mini_dragged then actions.restore(); end
        if not imgui.IsMouseDown(0) then ui.mini_dragged = false; end
    end
    imgui.End();
    imgui.PopStyleColor(5);
    imgui.PopStyleVar(2);
end

-- The in-game updater (ygo_update.lua, the same as YunaUI's): a few seconds after loading it asks GitHub for the newest
-- release; a newer one is said in chat once and shows a card - what's new, UPDATE / LATER / SKIP IT - while the YGO
-- window is open (or after /ygo update). UPDATE downloads the changed files, swaps them in and reloads YGO.
-- /ygo update: check now   /ygo update back: the version before   /ygo update off | on: the check by itself.
function actions.upd_frame()
    local U = actions.UPD;
    if U == nil then                                                 -- (loaded once; false when it isn't there or can't run here)
        actions.UPD = false;
        local ok_, m_ = pcall(dofile, base_path() .. 'ygo_update.lua');
        if not ok_ or type(m_) ~= 'table' or not m_.can() then return; end
        local cfg = setmetatable({}, { __index = function(_, k) return s[k]; end, __newindex = function(_, k, v) s[k] = v; end });
        m_.init({ cfg = cfg, save = function() settings.save(); end, msg = msg, version = addon.version, root = addon.path,
            reload = function() pcall(function() AshitaCore:GetChatManager():QueueCommand(1, '/addon reload yunagearopt'); end); end });
        m_.on_offer = function(tag)
            if ui.upd_said ~= tag then
                ui.upd_said = tag;
                msg('YunaGearOpt ' .. tostring(tag) .. ' is out (you have ' .. tostring(addon.version) .. '). Open /ygo to update.');
            end
        end;
        actions.UPD, ui.upd_t0 = m_, os.clock();
        return;
    end
    if not U then return; end
    if ui.upd_t0 and os.clock() - ui.upd_t0 > 6 then ui.upd_t0 = nil; pcall(U.check); end   -- (once, when the game has settled)
    if U.state == 'idle' or U.state == 'checking' then return; end
    if not (ui.open[1] or ui.upd_show) then return; end
    local sc = actions.sc;
    local nc, nv = push_theme();
    local fp = actions.push_font();
    local SW = 1920;
    pcall(function() SW = tonumber(imgui.GetIO().DisplaySize.x) or 1920; end);
    local PW = math.max(440, sc(480));
    imgui.SetNextWindowPos({ SW / 2 - PW / 2, sc(90) }, ImGuiCond_Appearing);
    imgui.SetNextWindowSize({ PW, 0 }, ImGuiCond_Always);
    imgui.PushStyleColor(ImGuiCol_WindowBg, { C.bg[1], C.bg[2], C.bg[3], 0.97 });
    imgui.PushStyleColor(ImGuiCol_Border, { C.gold[1], C.gold[2], C.gold[3], 0.7 });
    imgui.PushStyleVar(ImGuiStyleVar_WindowBorderSize, 1);
    imgui.PushStyleVar(ImGuiStyleVar_WindowRounding, sc(10));
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { sc(16), sc(14) });
    if imgui.Begin('##ygo_update', { true }, bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings, ImGuiWindowFlags_NoFocusOnAppearing)) then
        local tag = U.offer and U.offer.tag or (s.upd_tag or '');
        imgui.SetWindowFontScale(1.15);
        imgui.TextColored(C.gold, (U.state == 'done') and 'YUNAGEAROPT UPDATED' or ('YUNAGEAROPT ' .. tostring(tag) .. ' IS OUT'));
        imgui.SetWindowFontScale(1.0);
        imgui.Spacing();
        imgui.PushTextWrapPos(imgui.GetCursorPosX() + PW - sc(32));
        local bw = (imgui.GetContentRegionAvail() - sc(16)) / 3;
        if U.state == 'offer' then
            imgui.TextColored(C.muted, 'You have ' .. tostring(U.cur) .. '. What is new:');
            imgui.Spacing();
            local notes = U.offer.notes or {};
            for i = 1, math.min(#notes, 8) do
                local t = notes[i];
                if #t > 260 then t = t:sub(1, 257) .. '...'; end
                imgui.TextColored(C.text, '-  ' .. t);
            end
            if #notes == 0 then imgui.TextColored(C.text, 'Fixes and improvements.'); end
            imgui.Dummy({ 4, sc(8) });
            if U.dev and not U.test then                             -- (a development copy: told, never updated over)
                imgui.TextColored(C.muted, 'This is a development copy: it is not updated from here.');
                imgui.Dummy({ 4, sc(4) });
            else
                if accent_button('UPDATE##ygo_updgo', { bw, 0 }, true) then pcall(U.start); end
                if imgui.IsItemHovered() then imgui.SetTooltip('Downloads the files that changed, keeps a copy of the old ones,\nthen reloads YunaGearOpt. Your settings, sets and exports are not touched.'); end
                imgui.SameLine(0, sc(8));
            end
            if imgui.Button('LATER##ygo_updlater', { bw, 0 }) then pcall(U.later); ui.upd_show = false; end
            if imgui.IsItemHovered() then imgui.SetTooltip('Asked again the next time YunaGearOpt loads.'); end
            imgui.SameLine(0, sc(8));
            if imgui.Button('SKIP IT##ygo_updskip', { bw, 0 }) then pcall(U.skip); ui.upd_show = false; end
            if imgui.IsItemHovered() then imgui.SetTooltip('This version is not offered again.\n/ygo update still finds it.\n/ygo update off: never check by itself.'); end
        elseif U.state == 'listing' then
            imgui.TextColored(C.text, 'Looking at what changed...');
        elseif U.state == 'downloading' then
            imgui.TextColored(C.text, string.format('Downloading  %d / %d', U.done or 0, U.total or 0));
            local f_ = (U.total or 0) > 0 and (U.done or 0) / U.total or 0;
            imgui.PushStyleColor(ImGuiCol_PlotHistogram, C.gold);
            imgui.ProgressBar(f_, { PW - sc(32), sc(6) }, '');
            imgui.PopStyleColor();
            imgui.TextColored(C.muted, 'Keep playing: nothing changes until every file is here and checked.');
        elseif U.state == 'applying' then
            imgui.TextColored(C.text, 'Checking the files and swapping them in...');
        elseif U.state == 'done' then
            imgui.TextColored(C.text, 'Reloading YunaGearOpt...');
        else                                                         -- (failed / manual)
            imgui.TextColored({ 1, 0.62, 0.66, 1 }, tostring(U.why or 'The update did not go through.'));
            imgui.Dummy({ 4, sc(8) });
            if U.state == 'failed' and U.offer then
                if accent_button('TRY AGAIN##ygo_updretry', { bw, 0 }, true) then pcall(U.start); end
                imgui.SameLine(0, sc(8));
            end
            if imgui.Button('COPY LINK##ygo_updlink', { bw, 0 }) then
                if imgui.SetClipboardText and pcall(imgui.SetClipboardText, U.page()) then msg('Release page link copied: paste it in your browser.'); end
            end
            if imgui.IsItemHovered() then imgui.SetTooltip('Copies the release page link, to download it by hand.'); end
            imgui.SameLine(0, sc(8));
            if imgui.Button('CLOSE##ygo_updclose', { bw, 0 }) then pcall(U.later); ui.upd_show = false; end
        end
        imgui.PopTextWrapPos();
    end
    imgui.End();
    imgui.PopStyleVar(3);
    imgui.PopStyleColor(2);
    if fp then imgui.PopFont(); end
    imgui.PopStyleVar(nv);
    imgui.PopStyleColor(nc);
end
function actions.upd_command(arg)                                    -- /ygo update [back | on | off]
    local U = actions.UPD;
    if not U then
        if rawget(_G, 'YGO_ASHITA') then msg('On Ashita, get new versions from ' .. addon.link .. '/releases/latest (unzip over Ashita\\addons\\yunagearopt)');
        else msg('Updating from inside the game needs VanaCore with downloads (vana.http). Get new versions from ' .. addon.link); end
        return;
    end
    if arg == 'off' or arg == 'on' then
        s.upd_check = (arg == 'on');
        pcall(settings.save);
        msg('Check for new versions when YGO loads: ' .. (s.upd_check and 'ON' or 'OFF') .. '   (/ygo update on | off)');
    elseif arg == 'back' then
        pcall(U.back);
    else
        ui.upd_show = true;
        if U.dev and not U.test then msg('This is a development copy (it has a .git folder): it can check, but it is never updated from here.'); end
        msg('Asking GitHub for a newer YunaGearOpt (you have ' .. tostring(addon.version) .. ')...');
        pcall(U.check, true);
    end
end
local function draw_ui()
    if data == nil then return; end
    if not ui.open[1] then
        if s.mini_logo then actions.draw_mini_logo(); end
        if ui.bag_open then
            local nc, nv = push_theme();
            local fp = actions.push_font();
            actions.draw_tools();
            if fp then imgui.PopFont(); end
            imgui.PopStyleVar(nv);
            imgui.PopStyleColor(nc);
        end
        return;
    end
    if icons.err and not icons.warned then
        icons.warned = true;
        msg('Item icons could not be brightened (' .. icons.err .. '); they show at normal brightness.');
    end
    if not bis.done then bis_step(); end
    if ui.dirty then recompute(); end
    if ui.theme_applied ~= 'neon' then pcall(actions.apply_theme); end   -- (the look, before the colours go in)
    local nc, nv = push_theme();
    local fontpushed = actions.push_font();
    if s.compact then draw_lazy(); else draw_full(); end
    draw_notice();
    draw_export_confirm();
    actions.draw_import_xml_confirm();
    actions.draw_tools();
    if fontpushed then imgui.PopFont(); end
    imgui.PopStyleVar(nv);
    imgui.PopStyleColor(nc);
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------
settings.register('settings', 'ygo_settings_update', function(e)
    if e ~= nil then
        s = e;
        s.picks = actions.plain(s.picks or {});
        s.set_removed = actions.plain(s.set_removed or {});
        s.set_added = actions.plain(s.set_added or {});
        s.macros = actions.plain(s.macros or {});
        s.ammo_swap = actions.plain(s.ammo_swap or {});
        s.weapon_swap = actions.plain(s.weapon_swap or {});
        actions.fix_weapon_mode();
        ui.pins, ui.dirty = s.picks, true;
    end
end);

-- A thank-you card, shown ONCE - the first time the YGO window is opened after this update (or a new install) - and
-- never again: YGO is free; support on Ko-fi means more time for fixes, help and updates. /ygo thanks shows it again.
-- The SUPPORT link in the window's header stays for later.
function actions.ty_frame()
    if s.thanks_v1 == true and not ui.ty_force then ui.ty_f = nil; return; end
    if not (ui.open[1] or ui.ty_force) then return; end
    local U = actions.UPD;
    if U and U.state and U.state ~= 'idle' and U.state ~= 'checking' then return; end   -- (the update card first)
    if s.thanks_v1 ~= true then s.thanks_v1, ui.ty_force = true, true; settings.save(); end   -- (seen once: never again)
    local url = (data and data.support_url) or 'https://ko-fi.com/yunasxi';
    local function done_() s.thanks_v1, ui.ty_force, ui.ty_f = true, nil, nil; settings.save(); end
    local sc = actions.sc;
    local nc, nv = push_theme();
    local fp = actions.push_font();
    local SW = 1920;
    pcall(function() SW = tonumber(imgui.GetIO().DisplaySize.x) or 1920; end);
    local PW = math.max(420, sc(460));
    imgui.SetNextWindowPos({ SW / 2 - PW / 2, sc(110) }, ImGuiCond_Appearing);
    imgui.SetNextWindowSize({ PW, 0 }, ImGuiCond_Always);
    if not ui.ty_f then imgui.SetNextWindowFocus(); ui.ty_f = true; end   -- (only when it opens: every frame broke clicks)
    imgui.PushStyleColor(ImGuiCol_WindowBg, { C.bg[1], C.bg[2], C.bg[3], 0.97 });
    imgui.PushStyleColor(ImGuiCol_Border, { C.gold[1], C.gold[2], C.gold[3], 0.55 });
    imgui.PushStyleVar(ImGuiStyleVar_WindowBorderSize, 1);
    imgui.PushStyleVar(ImGuiStyleVar_WindowRounding, sc(10));
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, { sc(18), sc(16) });
    if imgui.Begin('##ygo_thanks', { true }, bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse, ImGuiWindowFlags_NoSavedSettings)) then
        imgui.SetWindowFontScale(1.15);
        imgui.TextColored(C.gold, 'THANK YOU FOR USING YUNAGEAROPT');
        imgui.SetWindowFontScale(1.0);
        imgui.Spacing();
        imgui.PushTextWrapPos(imgui.GetCursorPosX() + PW - sc(36));
        imgui.TextColored(C.text, 'YunaGearOpt is free, and it stays free - every part of it, for everyone.');
        imgui.Dummy({ 4, sc(6) });
        imgui.TextColored(C.text, 'It is made and looked after by one person. Support on Ko-fi turns into more time for it: quicker fixes, help when something breaks, and new updates.');
        imgui.Dummy({ 4, sc(6) });
        imgui.TextColored(C.muted, 'Completely optional - nothing changes either way. This card only shows once.');
        imgui.Dummy({ 4, sc(12) });
        local bw = (imgui.GetContentRegionAvail() - sc(8)) / 2;
        if accent_button('SUPPORT ON KO-FI##ygo_tyk', { bw, 0 }, true) then pcall(actions.open_url, url); done_(); end
        if imgui.IsItemHovered() then imgui.SetTooltip('Opens ko-fi.com/yunasxi in your browser.'); end
        imgui.SameLine(0, sc(8));
        if imgui.Button('CLOSE##ygo_tyc', { bw, 0 }) then done_(); end
        imgui.Dummy({ 4, sc(6) });
        imgui.TextColored(C.muted, 'The SUPPORT link at the top of the YGO window is there if you ever want it later.');
        imgui.PopTextWrapPos();
    end
    imgui.End();
    imgui.PopStyleVar(3);
    imgui.PopStyleColor(2);
    if fp then imgui.PopFont(); end
    imgui.PopStyleVar(nv);
    imgui.PopStyleColor(nc);
end
ashita.events.register('load', 'ygo_load', function() load_data(); actions.load_font(); end);
ashita.events.register('unload', 'ygo_unload', function() settings.save(); end);
ashita.events.register('d3d_present', 'ygo_present', function()
    run_timers(); look.watch();
    if ui.late_cure_at then pcall(actions.late_cure_tick); end
    draw_ui();
    pcall(actions.jug_window);                                       -- (BST: the small jug window)
    do local oku = pcall(actions.upd_frame); if not oku then actions.UPD = false; end end
    pcall(actions.ty_frame);                                         -- (the one-time thank-you card)
end);

-- Phalanx received for LegacyAC (logic from phalanx.lua): XML rules can't see an incoming Phalanx, so when one
-- starts on you the addon locks the PhalanxRcv set on with /la set for a few seconds. Only for jobs whose
-- exported XML has that set, and only while LegacyAC is loaded. (LuAshitacast / GearSwap exports do this themselves.)
local function phalanx_for_legacyac(e)
    local prc = data and data.phalanx_received;
    if prc == nil then return; end
    local job = JOBS[main_job()];
    if not (',' .. (s.xml_phalanx or '') .. ','):find(',' .. job .. ',', 1, true) then return; end
    local okL, loaded = true, actions.legacyac_loaded();
    if not (okL and loaded) then return; end
    local single, party = {}, {};
    for _, id in ipairs(prc.single or {}) do single[id] = true; end
    for _, id in ipairs(prc.party or {}) do party[id] = true; end

    local raw, pos, max = e.data_raw, 40, e.size * 8;
    local function bits(n)
        if pos + n >= max then max = 0; return 0; end
        local v = ashita.bits.unpack_be(raw, 0, pos, n);
        pos = pos + n;
        return v;
    end
    local actor = bits(32);
    local targets = bits(6);
    pos = pos + 4;
    bits(4); bits(32); bits(32);                           -- action type, id, recast
    local me = GetPlayerEntity();
    local my_id = me and me.ServerId or 0;
    local pm = AshitaCore:GetMemoryManager():GetParty();
    local function in_party(id)
        for i = 0, 5 do if pm:GetMemberServerId(i) == id then return true; end end
        return false;
    end
    for _ = 1, targets do
        local target = bits(32);
        local count = bits(4);
        for _ = 1, count do
            bits(5); bits(12); bits(7); bits(3);            -- reaction, animation, effect, knockback
            local param = bits(17);
            local message = bits(10);
            bits(31);
            if bits(1) == 1 then bits(10); bits(17); bits(10); end
            if bits(1) == 1 then bits(10); bits(14); bits(10); end
            if message == 3 or message == 327 then
                local hold = nil;
                if single[param] and target == my_id then hold = prc.single_time or 5;
                elseif party[param] and in_party(actor) then hold = prc.party_time or 8; end
                if hold then
                    AshitaCore:GetChatManager():QueueCommand(1, string.format('/la set %s %d', prc.set, hold));
                    return;
                end
            end
        end
    end
end

-- COR: your roll's total in chat next to its lucky / unlucky numbers (Phantom Roll and Double-Up). /ygo rolls on | off.
-- { name, lucky, unlucky } by ability id (LandSandBoat sql/abilities.sql); Double-Up is 123.
actions.ROLLS = {
    [98] = { "Fighter's Roll", 5, 9 },
    [99] = { "Monk's Roll", 3, 7 },
    [100] = { "Healer's Roll", 3, 7 },
    [101] = { "Wizard's Roll", 5, 9 },
    [102] = { "Warlock's Roll", 4, 8 },
    [103] = { "Rogue's Roll", 5, 9 },
    [104] = { "Gallant's Roll", 3, 7 },
    [105] = { "Chaos Roll", 4, 8 },
    [106] = { "Beast Roll", 4, 8 },
    [107] = { "Choral Roll", 2, 6 },
    [108] = { "Hunter's Roll", 4, 8 },
    [109] = { "Samurai Roll", 2, 6 },
    [110] = { "Ninja Roll", 4, 8 },
    [111] = { "Drachen Roll", 4, 8 },
    [112] = { "Evoker's Roll", 5, 9 },
    [113] = { "Magus's Roll", 2, 6 },
    [114] = { "Corsair's Roll", 5, 9 },
    [115] = { "Puppet Roll", 3, 7 },
    [116] = { "Dancer's Roll", 3, 7 },
    [117] = { "Scholar's Roll", 2, 6 },
    [118] = { "Bolter's Roll", 3, 9 },
    [119] = { "Caster's Roll", 2, 7 },
    [120] = { "Courser's Roll", 3, 9 },
    [121] = { "Blitzer's Roll", 4, 9 },
    [122] = { "Tactician's Roll", 5, 8 },
    [302] = { "Allies' Roll", 3, 10 },
    [303] = { "Miser's Roll", 5, 7 },
    [304] = { "Companion's Roll", 2, 10 },
    [305] = { "Avenger's Roll", 4, 8 },
    [390] = { "Naturalist's Roll", 3, 7 },
    [391] = { "Runeist's Roll", 4, 8 },
};
function actions.roll_info(e)
    if s.roll_info == false then return; end
    local raw, pos, max = e.data_raw, 40, e.size * 8;
    local function bits(n)
        if pos + n >= max then max = 0; return 0; end
        local v = ashita.bits.unpack_be(raw, 0, pos, n);
        pos = pos + n;
        return v;
    end
    local actor = bits(32);
    local targets = bits(6);
    pos = pos + 4;
    local category = bits(4);
    local ability = bits(32);
    bits(32);                                                      -- (recast)
    if category ~= 6 or targets < 1 then return; end
    local me = GetPlayerEntity();
    if not (me and me.ServerId == actor) then return; end          -- (your own rolls only)
    if ability ~= 123 and actions.ROLLS[ability] == nil then return; end
    bits(32);                                                      -- (the first target)
    if bits(4) < 1 then return; end
    bits(5); bits(12); bits(7); bits(3);
    local total = bits(17);
    local message = bits(10);
    if ability ~= 123 then ui.last_roll = ability; end
    local r = actions.ROLLS[ability ~= 123 and ability or (ui.last_roll or -1)];
    if r == nil then return; end
    local name, lucky, unlucky = r[1], r[2], r[3];
    if message == 426 then
        msg(string.format('%s: BUST', name));
    elseif message == 420 or message == 424 then
        local tag = (total == lucky and '  (Lucky!)') or (total == unlucky and '  (Unlucky)') or (total == 11 and '  (11!)') or '';
        msg(string.format('%s: %d%s  -  lucky %d, unlucky %d', name, total, tag, lucky, unlucky));
    end
end

ashita.events.register('packet_in', 'ygo_phalanx', function(e)
    if e.id == 0x28 then pcall(phalanx_for_legacyac, e); pcall(actions.roll_info, e);
    elseif e.id == 0x0A then pcall(look.zoned); end           -- 0x0A = you entered a zone
end);

ashita.events.register('packet_out', 'ygo_lockstyle_out', function(e)
    if e.id == 0x53 then pcall(look.outgoing, e); end
end);

ashita.events.register('command', 'ygo_command', function(e)
    local args = e.command:args();
    if #args == 0 then return; end
    -- Accepts /ygo, //ygo, /yunagearopt and //yunagearopt
    local cmd = args[1]:lower():gsub('^/+', '');
    if cmd == 'nexus' then e.blocked = true; actions.use_nexus(); return; end            -- /nexus, /crafter: typed straight
    if cmd == 'crafter' then e.blocked = true; actions.crafter(args[2], false, args[3]); return; end
    if cmd == 'fishing' then e.blocked = true; actions.crafter(args[2], true); return; end
    if cmd ~= 'yunagearopt' and cmd ~= 'ygo' then return; end
    e.blocked = true;
    local sub = (args[2] or ''):lower();
    if sub == '' then
        ui.open[1] = not ui.open[1];
        if ui.open[1] then ui.job, ui.set_idx = main_job(), 1; scan(); ui.notice = not s.hide_notice; s.mini_logo = false; end
    elseif sub == 'notice' then
        s.hide_notice = false;
        ui.open[1], ui.notice = true, true;
        if #owned == 0 then scan(); end
    elseif sub == 'compact' or sub == 'lazy' then
        if not ui.open[1] then ui.notice = not s.hide_notice; end
        s.compact = not s.compact;
        ui.open[1] = true;
        if #owned == 0 then scan(); end
    elseif sub == 'scan' then
        msg(string.format('Scanned %d pieces (%d augmented).', scan(), ui.augmented));
    elseif sub == 'export' or sub == 'xml' then
        if #owned == 0 then scan(); end
        ui.job, ui.dirty, ui.open[1] = main_job(), true, true;
        ask_export('xml');            -- same confirmation window as the buttons
    elseif sub == 'warp' then
        do_warp();
    elseif sub == 'nexus' then
        actions.use_nexus();
    elseif sub == 'crafter' or sub == 'craft' then
        actions.crafter(args[3], false, args[4]);
    elseif sub == 'fishing' or sub == 'fish' then
        actions.crafter(args[3], true);
    elseif sub == 'jugs' or sub == 'jug' then                         -- /ygo jugs: the BST jug window on / off
        s.jug_window = (s.jug_window == false);
        pcall(settings.save);
        msg('BST jug window: ' .. (s.jug_window and 'ON (shows while you are BST)' or 'OFF') .. '. /ygo jugs switches it.');
    elseif sub == 'exp' then
        actions.use_exp_ring(args[3]);
    elseif sub == 'lockstyle' or sub == 'ls' then
        look.apply(main_job(), false);
    elseif sub == 'augcheck' or sub == 'augments' then
        actions.augment_report();
    elseif sub == 'lac' then
        if #owned == 0 then scan(); end
        ui.job, ui.dirty, ui.open[1] = main_job(), true, true;
        ask_export('lac');            -- same confirmation window as the buttons
    elseif sub == 'gs' or sub == 'gearswap' then
        if #owned == 0 then scan(); end
        ui.job, ui.dirty, ui.open[1] = main_job(), true, true;
        ask_export('gs');            -- same confirmation window as the buttons
    elseif sub == 'equip' then
        if #owned == 0 then scan(); end
        if args[3] then
            ui.job = main_job();
            ui.sets = build_sets(ui.job);
            for i, d in ipairs(ui.sets) do
                if d.name:lower() == args[3]:lower() then ui.set_idx = i; end
            end
            ui.dirty = true;
        end
        recompute();
        equip_current_set();
    elseif sub == 'cancelshadows' then
        actions.cancel_shadows();
    elseif sub == 'latecure' then
        actions.late_cure_start(args[3], args[4]);
    elseif sub == 'preview' then                                     -- /ygo preview 52 | off (LEVEL preview in the window)
        local n = tonumber(args[3] or '');
        if n then ui.preview_lv, ui.preview_job = math.floor(n), ui.job; else ui.preview_lv = nil; end
        ui.dirty = true;
        msg(actions.preview_level() and ('Previewing your sets at level ' .. actions.preview_level() .. ' (/ygo preview off to go back).')
            or 'Level preview off: your sets at your own level.');
    elseif sub == 'thanks' then ui.ty_force = true;                  -- /ygo thanks: the thank-you card again
    elseif sub == 'update' then                                      -- /ygo update [back | on | off] (the in-game updater)
        actions.upd_command((args[3] or ''):lower());
    elseif sub == 'rolls' then                                       -- /ygo rolls on | off (COR: roll totals in chat)
        if args[3] == 'off' then s.roll_info = false; elseif args[3] == 'on' then s.roll_info = true;
        else s.roll_info = (s.roll_info == false); end
        pcall(settings.save);
        msg('COR roll numbers in chat: ' .. ((s.roll_info == false) and 'OFF' or 'ON') .. '   (/ygo rolls on | off)');
    elseif sub == 'lacfolder' or sub == 'lacdir' then                -- /ygo lacfolder [name]: LuAshitacast exports into a subfolder
        local f = table.concat(args, ' ', 3):gsub('^%s+', ''):gsub('%s+$', '');
        if f:find('..', 1, true) or f:find(':', 1, true) then msg('Use a folder name inside your character folder, e.g. /ygo lacfolder ygo'); return; end
        s.lac_folder = (f ~= '') and f or nil;
        pcall(settings.save);
        if s.lac_folder then
            msg('LuAshitacast exports now go to config\\addons\\luashitacast\\<Name_ID>\\' .. actions.lac_sub() .. 'JOB.lua. /ygo lacfolder (nothing after it) = back to normal.');
        else
            msg('LuAshitacast exports go to config\\addons\\luashitacast\\<Name_ID>\\JOB.lua again (normal).');
        end
    elseif sub == 'levelsync' then                                   -- /ygo levelsync on | off (level sync gear in exports)
        if args[3] == 'off' then s.level_sets = false; elseif args[3] == 'on' then s.level_sets = true; end
        pcall(settings.save);
        msg('Level sync gear in your exports: ' .. ((s.level_sets == false) and 'OFF' or 'ON')
            .. ' (your best gear for every lower level, picked by your level in game). Re-export to apply. /ygo levelsync on | off');
    elseif sub == 'scale' then                                       -- /ygo scale 200 | + | -  (Window scale)
        local a = args[3];
        if a == '+' or a == 'up' or a == 'bigger' then actions.scale_step(1);
        elseif a == '-' or a == 'down' or a == 'smaller' then actions.scale_step(-1);
        elseif tonumber((a or ''):gsub('%%', ''), 10) then
            local n = tonumber((a:gsub('%%', ''))) / 100;
            s.ui_scale = math.max(0.8, math.min(3.0, n));
            pcall(settings.save);
        end
        msg(string.format('Window scale: %d%% (the biggest that fits your screen: %d%%). Change it with /ygo scale 150, or Ctrl + mouse wheel over the window.',
            math.floor(actions.user_scale() * 100 + 0.5), math.floor(actions.max_scale() * 100 + 0.5)));
    elseif sub == 'curelead' then
        local n = tonumber(args[3]);
        if n and n >= 0 and n <= 5 then
            s.cure_lead = n;
            settings.save();
            local hold = math.max(1, math.floor(n + 0.75));
            msg(string.format('Late Cure: the Cure set now goes on %.2f seconds before the cast lands; your gear is back 0.25 s after it.', hold - 0.25));
        else
            msg(string.format('Late Cure: the Cure set goes on %.1f seconds before the cast lands. Change it with /ygo curelead <0-5>'
                .. ' (higher = earlier, safer if Cures land without the Cure set).', tonumber(s.cure_lead) or 1.5));
        end
    elseif sub == 'bags' or sub == 'bagcheck' then
        ui.bag_open = true;
        if #owned == 0 then scan(); end
        ui.job = main_job();
        actions.bag_check(false);
    elseif sub == 'reload' then
        base_cache = {};
        bis_reset();
        if load_data() then scan(); msg('Data reloaded.'); end
    elseif sub == 'debug' and args[3] then
        local name = table.concat(args, ' ', 3):lower();
        local found = false;
        local function dump(t)
            local p = {};
            for k, v in pairs(t) do table.insert(p, label_of(k) .. ' ' .. fmt_num(v)); end
            table.sort(p);
            return #p > 0 and table.concat(p, ', ') or 'none';
        end
        for _, item in ipairs(owned) do
            if item.name:lower() == name then
                found = true;
                local hex = {};
                if item.rd then for i = 0, 11 do table.insert(hex, string.format('%02X', item.rd(i))); end end
                msg(string.format('%s (%s)', item.name, item.where));
                local jl = {};
                for j = 1, #JOBS do if bit.band(item.jobs, bit.lshift(1, j)) ~= 0 then table.insert(jl, JOBS[j]); end end
                msg('  Jobs (game data): ' .. (#jl > 0 and table.concat(jl, ' ') or 'none') .. string.format('  [mask 0x%X]', item.jobs));
                msg('  Description: ' .. (item.desc or ''):gsub('[\r\n]', ' '));
                msg('  Base: ' .. dump(item.base));
                msg('  Augments: ' .. dump(item.aug));
                if #item.unknown > 0 then
                    local ids = {};
                    for _, id in ipairs(item.unknown) do table.insert(ids, tostring(id)); end
                    msg('  Unrecognized augment IDs: ' .. table.concat(ids, ', '));
                end
                msg('  Raw: ' .. (#hex > 0 and table.concat(hex, ' ') or 'n/a'));
            end
        end
        if not found then msg('Item not found in your bags: ' .. name); end
    else
        msg('Commands: /ygo or //ygo | /ygo lazy | /ygo xml | /ygo lac | /ygo gs | /ygo equip [SetName] | /ygo scan | /ygo export | /ygo reload | /ygo debug <item name>');
    end
    settings.save();
end);

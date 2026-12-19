---@class QuestieItemBlacklist
local QuestieItemBlacklist = QuestieLoader:CreateModule("QuestieItemBlacklist")

---true hides source guidance. "vendors" keeps friendly vendors and suppresses drops.
---@return table<ItemId, true|"vendors">
function QuestieItemBlacklist:Load()
    return {
        -- Unlimited vendor stock
        [1179] = "vendors", -- Ice Cold Milk
        [3927] = "vendors", -- Fine Aged Cheddar
        [8932] = "vendors", -- Alterac Swiss

        -- Common materials and consumables
        [765] = true, -- Silverleaf
        [774] = true, -- Malachite
        [783] = true, -- Light Hide
        [785] = true, -- Mageroyal
        [929] = true, -- Healing Potion
        [1206] = true, -- Moss Agate
        [1210] = true, -- Shadowgem
        [1529] = true, -- Jade
        [1705] = true, -- Lesser Moonstone
        [2318] = true, -- Light Leather
        [2319] = true, -- Medium Leather
        [2447] = true, -- Peacebloom
        [2449] = true, -- Earthroot
        [2450] = true, -- Briarthorn
        [2452] = true, -- Swiftthistle
        [2453] = true, -- Bruiseweed
        [2455] = true, -- Minor Mana Potion
        [2589] = true, -- Linen Cloth
        [2592] = true, -- Wool Cloth
        [2842] = true, -- Silver Bar
        [2934] = true, -- Ruined Leather Scraps
        [2997] = true, -- Bolt of Woolen Cloth
        [3355] = true, -- Wild Steelbloom
        [3356] = true, -- Kingsblood
        [3357] = true, -- Liferoot
        [3358] = true, -- Khadgar's Whisker
        [3369] = true, -- Grave Moss
        [3818] = true, -- Fadeleaf
        [3819] = true, -- Wintersbite
        [3820] = true, -- Stranglekelp
        [3821] = true, -- Goldthorn
        [3864] = true, -- Citrine
        [4232] = true, -- Medium Hide
        [4234] = true, -- Heavy Leather
        [4235] = true, -- Heavy Hide
        [4265] = true, -- Heavy Armor Kit
        [4304] = true, -- Thick Leather
        [4306] = true, -- Silk Cloth
        [4338] = true, -- Mageweave Cloth
        [4625] = true, -- Firebloom
        [7079] = true, -- Globe of Water
        [7909] = true, -- Aquamarine
        [7910] = true, -- Star Ruby
        [8153] = true, -- Wildvine
        [8169] = true, -- Thick Hide
        [8170] = true, -- Rugged Leather
        [8171] = true, -- Rugged Hide
        [8244] = true, -- Flawless Draenethyst Sphere
        [8831] = true, -- Purple Lotus
        [8836] = true, -- Arthas' Tears
        [8838] = true, -- Sungrass
        [8839] = true, -- Blindweed
        [8845] = true, -- Ghost Mushroom
        [8846] = true, -- Gromsblood
        [8956] = true, -- Oil of Immolation
        [9061] = true, -- Goblin Rocket Fuel
        [10561] = true, -- Mithril Casing
        [10593] = true, -- Imperfect Draenethyst Fragment
        [11178] = true, -- Large Radiant Shard
        [12207] = true, -- Giant Egg
        [12361] = true, -- Blue Sapphire
        [12363] = true, -- Arcane Crystal
        [12364] = true, -- Huge Emerald
        [12799] = true, -- Large Opal
        [12800] = true, -- Azerothian Diamond
        [12811] = true, -- Righteous Orb
        [13422] = true, -- Stonescale Eel
        [13444] = true, -- Major Mana Potion
        [13446] = true, -- Major Healing Potion
        [13461] = true, -- Greater Arcane Protection Potion
        [13463] = true, -- Dreamfoil
        [13464] = true, -- Golden Sansam
        [13465] = true, -- Mountain Silversage
        [13466] = true, -- Plaguebloom
        [13467] = true, -- Icecap
        [13468] = true, -- Black Lotus
        [13757] = true, -- Lightning Eel
        [14047] = true, -- Runecloth
        [14048] = true, -- Bolt of Runecloth
        [14227] = true, -- Ironweb Spider Silk
        [14344] = true, -- Large Brilliant Shard
        [14530] = true, -- Heavy Runecloth Bandage
        [15417] = true, -- Devilsaur Leather
        [15419] = true, -- Warbear Leather
        [15422] = true, -- Frostsaber Leather
        [15423] = true, -- Chimera Leather
        [15564] = true, -- Rugged Armor Kit
        [15992] = true, -- Dense Blasting Powder
        [17012] = true, -- Core Leather
        [18335] = true, -- Pristine Black Diamond
        [19440] = true, -- Powerful Anti-Venom
        [19767] = true, -- Primal Bat Leather
        [19768] = true, -- Primal Tiger Leather
        [20452] = true, -- Smoked Desert Dumplings
        [20520] = true, -- Dark Rune

        -- The Green Hills of Stranglethorn
        [2725] = true,
        [2728] = true,
        [2730] = true,
        [2732] = true,
        [2734] = true,
        [2735] = true,
        [2738] = true,
        [2740] = true,
        [2742] = true,
        [2744] = true,
        [2745] = true,
        [2748] = true,
        [2749] = true,
        [2750] = true,
        [2751] = true,

        -- Shredder Operating Manual
        [16645] = true,
        [16646] = true,
        [16647] = true,
        [16648] = true,
        [16649] = true,
        [16650] = true,
        [16651] = true,
        [16652] = true,
        [16653] = true,
        [16654] = true,
        [16655] = true,
        [16656] = true,

        -- Zul'Gurub coins and bijous
        [19698] = true,
        [19699] = true,
        [19700] = true,
        [19701] = true,
        [19702] = true,
        [19703] = true,
        [19704] = true,
        [19705] = true,
        [19706] = true,
        [19707] = true,
        [19708] = true,
        [19709] = true,
        [19710] = true,
        [19711] = true,
        [19712] = true,
        [19713] = true,
        [19714] = true,
        [19715] = true,

        -- Ahn'Qiraj scarabs and idols
        [20858] = true,
        [20859] = true,
        [20860] = true,
        [20861] = true,
        [20862] = true,
        [20863] = true,
        [20864] = true,
        [20865] = true,
        [20866] = true,
        [20867] = true,
        [20868] = true,
        [20869] = true,
        [20870] = true,
        [20871] = true,
        [20872] = true,
        [20873] = true,
        [20874] = true,
        [20875] = true,
        [20876] = true,
        [20877] = true,
        [20878] = true,
        [20879] = true,

        -- Dungeon set belts and bracers
        [16671] = true, -- Bindings of Elements
        [16673] = true, -- Cord of Elements
        [16680] = true, -- Beaststalker's Belt
        [16681] = true, -- Beaststalker's Bindings
        [16683] = true, -- Magister's Bindings
        [16685] = true, -- Magister's Belt
        [16696] = true, -- Devout Belt
        [16697] = true, -- Devout Bracers
        [16702] = true, -- Dreadmist Belt
        [16703] = true, -- Dreadmist Bracers
        [16710] = true, -- Shadowcraft Bracers
        [16713] = true, -- Shadowcraft Belt
        [16714] = true, -- Wildheart Bracers
        [16716] = true, -- Wildheart Belt
        [16722] = true, -- Lightforge Bracers
        [16723] = true, -- Lightforge Belt
        [16735] = true, -- Bracers of Valor
        [16736] = true, -- Belt of Valor

        -- Argent Dawn turn-ins
        [22525] = true, -- Crypt Fiend Parts
        [22526] = true, -- Bone Fragments
        [22527] = true, -- Core of Elements
        [22528] = true, -- Dark Iron Scraps
        [22529] = true, -- Savage Frond

        -- Burning Crusade materials and turn-ins
        [21887] = true, -- Knothide Leather
        [22445] = true, -- Arcane Dust
        [22572] = true, -- Mote of Air
        [22573] = true, -- Mote of Earth
        [22574] = true, -- Mote of Fire
        [22575] = true, -- Mote of Life
        [22576] = true, -- Mote of Mana
        [22577] = true, -- Mote of Shadow
        [22578] = true, -- Mote of Water
        [22786] = true, -- Dreaming Glory
        [22790] = true, -- Ancient Lichen
        [22829] = true, -- Super Healing Potion
        [22832] = true, -- Super Mana Potion
        [23445] = true, -- Fel Iron Bar
        [23793] = true, -- Heavy Knothide Leather
        [24368] = true, -- Coilfang Armaments
        [24401] = true, -- Unidentified Plant Parts
        [26042] = true, -- Oshu'gun Crystal Powder Sample
        [26043] = true, -- Oshu'gun Crystal Powder Sample
        [29425] = true, -- Mark of Kil'jaeden
        [29426] = true, -- Firewing Signet
        [29460] = true, -- Ethereum Prison Key
        [29739] = true, -- Arcane Tome
        [29740] = true, -- Fel Armament
        [30809] = true, -- Mark of Sargeras
        [30810] = true, -- Sunfury Signet
        [32569] = true, -- Apexis Shard

        -- Wrath materials and turn-ins
        [33470] = true, -- Frostweave Cloth
        [42780] = true, -- Relic of Ulduar
        [43013] = true, -- Chilled Meat
    }
end

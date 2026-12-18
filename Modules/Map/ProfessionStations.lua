---@class ProfessionStations
local ProfessionStations = QuestieLoader:CreateModule("ProfessionStations")
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
local l10n = QuestieLoader:ImportModule("l10n")

local professionKeys = QuestieProfessions.professionKeys

-- Anvils, forges, and labs use AzerothCore gameobject_template spell focuses
-- (type 8, Data0 values 1, 3, and 663 respectively).
-- The generated object DB supplies all spawn locations and phase restrictions.
ProfessionStations.categories = {
    ["Anvil"] = {
        icon = "Interface\\Icons\\INV_Hammer_20",
        professions = {professionKeys.BLACKSMITHING, professionKeys.ENGINEERING},
        objectIds = {
            1684, 1744, 1748, 1752, 1796, 1897, 2010, 2014, 2572, 2574,
            2726, 2729, 3187, 3222, 4087, 4088, 4089, 17191, 19874, 20689,
            20739, 20900, 21270, 21678, 21701, 23302, 23303, 32570, 32571, 32572,
            32573, 32574, 32575, 32576, 32577, 32578, 32580, 32581, 32582, 32583,
            32584, 32585, 32586, 32587, 32588, 32589, 32590, 32591, 32592, 32593,
            32594, 32595, 32596, 32847, 32848, 32849, 32850, 32851, 32852, 34025,
            34026, 34027, 34028, 34029, 34030, 34031, 34032, 34033, 34034, 34035,
            34036, 34037, 34038, 38492, 38493, 38494, 38495, 40303, 50468, 50830,
            51702, 51703, 51704, 51705, 51706, 51707, 51948, 60967, 60968, 61035,
            61036, 77813, 92011, 92419, 92489, 104555, 113753, 123211, 123212, 123213,
            123244, 130666, 130667, 138316, 141839, 141840, 142077, 144132, 146441, 147036,
            147037, 147038, 147039, 147040, 147041, 147042, 147043, 147044, 147045, 147046,
            147047, 147048, 147049, 147278, 147279, 147280, 147281, 147282, 147283, 147284,
            147784, 147785, 147786, 147787, 147788, 147789, 147790, 147791, 147792, 147793,
            147794, 147795, 147796, 147797, 147798, 147799, 148956, 148957, 148958, 148959,
            152032, 152033, 152041, 152046, 153240, 153460, 161489, 169966, 169968, 171713,
            171714, 171715, 173065, 173066, 173094, 175078, 175145, 175383, 175743, 175744,
            175852, 176508, 176894, 178685, 179862, 179864, 179887, 180914, 181131, 181596,
            181715, 181885, 181989, 182055, 182118, 182269, 182279, 182315, 182316, 182317,
            182861, 182862, 182863, 182967, 182968, 182969, 182970, 182971, 182972, 182973,
            182974, 182975, 182976, 182977, 182978, 182979, 182980, 182993, 183000, 183012,
            183016, 183019, 183031, 183034, 183120, 183148, 183218, 183346, 183348, 183483,
            183761, 183783, 183793, 183795, 183878, 184004, 184285, 184313, 184558, 184559,
            184616, 184686, 185602, 186137, 186140, 186142, 186232, 186434, 186485, 186557,
            186631, 186651, 186652, 187111, 187258, 187259, 187387, 188249, 188258, 188357,
            188397, 188453, 188606, 188622, 188623, 188652, 188684, 190456, 190496, 190525,
            190642, 190648, 190649, 190651, 190766, 191001, 191002, 191003, 191004, 191238,
            191345, 191503, 191504, 191506, 191507, 191635, 191636, 191637, 191638, 191639,
            191640, 192019, 192021, 192022, 192063, 192582, 192584, 192628, 192629, 192697,
            192830, 192832, 193125, 194127, 194467, 194488,
        },
    },
    ["Forge"] = {
        icon = "Interface\\Icons\\Spell_Fire_FlameBlades",
        professions = {professionKeys.MINING, professionKeys.ENGINEERING, professionKeys.JEWELCRAFTING},
        objectIds = {
            30, 1685, 1743, 1745, 1749, 1797, 1896, 2015, 2573, 2575,
            2727, 2728, 3223, 4090, 17190, 19902, 20738, 20986, 21271, 21679,
            23304, 23305, 24745, 24746, 34571, 34572, 38491, 50469, 50831, 50983,
            50984, 50985, 51949, 52175, 52176, 56897, 92490, 113754, 123207, 123208,
            123209, 123210, 130668, 138317, 141838, 141841, 142078, 144133, 147285, 148960,
            152034, 152042, 152045, 153459, 161487, 169969, 171716, 171717, 173063, 173064,
            173095, 175144, 175851, 176509, 176895, 178684, 179844, 179863, 179886, 179924,
            180913, 181130, 181716, 181884, 181990, 182056, 182117, 182270, 182278, 182860,
            183121, 183144, 183149, 183345, 183347, 183408, 183484, 183757, 183758, 183759,
            183760, 183782, 183818, 183942, 183943, 183944, 184146, 184286, 184303, 184617,
            184633, 184687, 184922, 184923, 186138, 186139, 186141, 186231, 186433, 186486,
            186556, 186630, 186653, 186654, 187112, 187256, 187388, 188250, 188257, 188354,
            188356, 188396, 188452, 188607, 188624, 188651, 188683, 190457, 190495, 190524,
            190650, 190652, 190765, 191237, 191287, 191288, 191346, 191505, 191508, 192020,
            192062, 192572, 192573, 192583, 192831, 193126, 194128, 194468, 194487,
        },
    },
    ["Alchemy Lab"] = {
        icon = "Interface\\Icons\\Trade_Alchemy",
        -- Alchemist Stone recipes still require focus 663 in the 3.3.5 spell data.
        professions = {professionKeys.ALCHEMY},
        objectIds = {
            176512, 177387, 180631, 180632, 183848, 183849, 187115, 191540, 191541, 194466,
        },
    },
    ["Moonwell"] = {
        icon = "Interface\\Icons\\inv_fabric_moonrag_01.blp",
        professions = {professionKeys.TAILORING},
        showObjectId = true,
        objectIds = {
            19549, 19550, 19551, 19552, -- Teldrassil
            20806, -- Ashenvale
            148501, -- Felwood
            174795, 175337, -- Darkshore
            177232, 177272, 177273, 177274, 177275, 177276,
            177277, 177278, 177279, 177280, 177281, -- Shared by multiple zones
            186218, -- Caverns of Time
        },
    },
}

function ProfessionStations.IsAvailable(station)
    for _, profession in ipairs(station.professions) do
        local known = QuestieProfessions:HasProfessionAndSkillLevel({profession})
        if known then return true end
    end
    return false
end

function ProfessionStations.Show(key, station)
    local title = Questie:Colorize(l10n(key), "white")
    for _, objectId in ipairs(station.objectIds) do
        if QuestieDB.ObjectPointers[objectId] then
            local body = not station.showObjectId and {} or nil
            QuestieMap:ShowObject(objectId, station.icon, 0.6, title, body, true, key)
        end
    end
end

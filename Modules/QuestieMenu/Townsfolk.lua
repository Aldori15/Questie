---@class Townsfolk
local Townsfolk = QuestieLoader:CreateModule("Townsfolk")

---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieProfessions
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")

local playerClass
local playerFaction
local petFoodVendorList, petFoodDiet, petFoodLevel, petFoodPlayerLevel
local lastPetDiet, lastPetLevel
local canReadStableDiet = true
local petFoodCategories = {"Meat", "Fish", "Cheese", "Bread", "Fungus", "Fruit", "Raw Meat", "Raw Fish"}
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")

-- ItemPetFood names reported by the Wrath client, keyed to the numeric food type.
local petFoodTypeByName = {
    ["Carne"] = 1, ["Fleisch"] = 1, ["Meat"] = 1, ["Viande"] = 1, ["Мясо"] = 1, ["肉"] = 1, ["고기"] = 1,
    ["Fisch"] = 2, ["Fish"] = 2, ["Peixe"] = 2, ["Pescado"] = 2, ["Poisson"] = 2, ["Рыба"] = 2, ["魚"] = 2,
    ["鱼"] = 2, ["생선"] = 2,
    ["Cheese"] = 3, ["Fromage"] = 3, ["Käse"] = 3, ["Queijo"] = 3, ["Queso"] = 3, ["Сыр"] = 3, ["乳酪"] = 3,
    ["奶酪"] = 3, ["치즈"] = 3,
    ["Bread"] = 4, ["Brot"] = 4, ["Pain"] = 4, ["Pan"] = 4, ["Pão"] = 4, ["Хлеб"] = 4, ["面包"] = 4, ["麵包"] = 4,
    ["빵"] = 4,
    ["Champignon"] = 5, ["Fungo"] = 5, ["Fungus"] = 5, ["Hongo"] = 5, ["Грибы"] = 5, ["蘑菇"] = 5, ["버섯"] = 5,
    ["Fruit"] = 6, ["Fruta"] = 6, ["Obst"] = 6, ["Фрукты"] = 6, ["水果"] = 6, ["과일"] = 6,
    ["Carne Crua"] = 7, ["Carne cruda"] = 7, ["Raw Meat"] = 7, ["Rohes Fleisch"] = 7, ["Viande crue"] = 7,
    ["Сырое мясо"] = 7, ["生肉"] = 7, ["날고기"] = 7,
    ["Peixe Cru"] = 8, ["Pescado crudo"] = 8, ["Poisson cru"] = 8, ["Raw Fish"] = 8, ["Roher Fisch"] = 8,
    ["Сырая рыба"] = 8, ["生魚"] = 8, ["生鱼"] = 8, ["날생선"] = 8,
}

local function _UpdatePlayerIdentity()
    local _, currentPlayerClass = UnitClass("player")
    local currentPlayerFaction = UnitFactionGroup("player")

    playerClass = currentPlayerClass or playerClass
    playerFaction = currentPlayerFaction or playerFaction

    return playerClass, playerFaction
end

local tinsert = tinsert
local sub, bitband, strlen = string.sub, bit.band, string.len

local professionKeys = QuestieProfessions.professionKeys
local playerVendorKeys = {
    ["Ammo"] = true,
    ["Bags"] = true,
    ["Drink"] = true,
    ["Food"] = true,
    ["Pet Food"] = true,
    ["Poisons"] = true,
    ["Potions"] = true,
    ["Reagents"] = true,
    ["Trade Goods"] = true,
}


local function _reformatVendors(lst, existingTable)
    local newList = existingTable or {}
    local seen = {}
    for _, id in ipairs(newList) do
        seen[id] = true
    end
    for k in pairs(lst) do
        if not seen[k] then
            tinsert(newList, k)
            seen[k] = true
        end
    end
    return newList
end

---Uses a table to fetch multiple townfolk types at the same time.
---@param folkTypes table<string, {mask: NpcFlags|integer, requireSubname: boolean, data: NpcId[]}>
local function _PopulateTownsfolkTypes(folkTypes) -- populate the table with all npc ids based on the given bitmask
    local count = 0
    for id, npcData in pairs(QuestieDB.npcData) do
        local flags = npcData[QuestieDB.npcKeys.npcFlags]
        for name, folkType in pairs(folkTypes) do
            if flags and folkType.mask and bitband(flags, folkType.mask) == folkType.mask then
                local npcName = npcData[QuestieDB.npcKeys.name]
                local subName = npcData[QuestieDB.npcKeys.subName]
                if npcName and sub(npcName, 1, 5) ~= "[DND]" then
                    if (not folkType.requireSubname) or (subName and strlen(subName) > 1) then
                        folkType.data[#folkType.data+1] = id
                    end
                end
            end
        end
        if count > 700 then -- 700 seems like a good number
            count = 0
            coroutine.yield()
        end
        count = count + 1
    end
    return folkTypes
end


function Townsfolk.Initialize()

    --? This datastructure is used in PopulateTownsfolkTypes to fetch multiple townfolk data in the same npc loop cycle
    ---@type table<string, {mask: NpcFlags|integer, requireSubname: boolean, data: NpcId[]}>
    local townsfolkData = {
        ["Repair"] = {
            mask = QuestieDB.npcFlags.REPAIR,
            requireSubname = false,
            data = {}
        },
        ["Auctioneer"] = {
            mask = QuestieDB.npcFlags.AUCTIONEER,
            requireSubname = false,
            data = {}
        },
        ["Banker"] = {
            mask = QuestieDB.npcFlags.BANKER,
            requireSubname = false,
            data = {}
        },
        ["Battlemaster"] = {
            mask = QuestieDB.npcFlags.BATTLEMASTER,
            requireSubname = false,
            data = {}
        },
        ["Flight Master"] = {
            mask = QuestieDB.npcFlags.FLIGHT_MASTER,
            requireSubname = false,
            data = {}
        },
        ["Innkeeper"] = {
            mask = QuestieDB.npcFlags.INNKEEPER,
            requireSubname = false,
            data = {}
        },
        ["Stable Master"] = { -- Used further down by hunters.
            mask = QuestieDB.npcFlags.STABLEMASTER,
            requireSubname = false,
            data = {}
        },
        ["Spirit Healer"] = {-- Used further down
            mask = QuestieDB.npcFlags.SPIRIT_HEALER,
            requireSubname = false,
            data = {}
        }
    }
    _PopulateTownsfolkTypes(townsfolkData)

    local townfolk = {
        ["Repair"] = townsfolkData["Repair"].data,
        ["Auctioneer"] = townsfolkData["Auctioneer"].data,
        ["Banker"] = townsfolkData["Banker"].data,
        ["Battlemaster"] = townsfolkData["Battlemaster"].data,
        ["Barber"] = {},
        ["Flight Master"] = townsfolkData["Flight Master"].data,
        ["Innkeeper"] = townsfolkData["Innkeeper"].data,
        ["Riding Trainer"] = {},
        ["Weapon Master"] = {}, -- populated below
    }

    ---@type table<ProfessionEnum, NpcId[]>
    local professionTrainers = {
        [professionKeys.FIRST_AID] = {},
        [professionKeys.BLACKSMITHING] = {},
        [professionKeys.LEATHERWORKING] = {},
        [professionKeys.ALCHEMY] = {},
        [professionKeys.HERBALISM] = {},
        [professionKeys.COOKING] = {},
        [professionKeys.MINING] = {},
        [professionKeys.TAILORING] = {},
        [professionKeys.ENGINEERING] = {},
        [professionKeys.ENCHANTING] = {},
        [professionKeys.FISHING] = {},
        [professionKeys.SKINNING] = {}
    }

    professionTrainers[professionKeys.JEWELCRAFTING] = {}
    professionTrainers[professionKeys.INSCRIPTION] = {}

    local count = 0
    for category, ids in pairs(Townsfolk.GetProfessionTrainers()) do
        local target = category == "RIDING" and townfolk["Riding Trainer"]
            or category == "WEAPON_MASTER" and townfolk["Weapon Master"]
            or professionTrainers[professionKeys[category]]
        if target then
            for _, id in ipairs(ids) do
                if QuestieDB.npcData[id] then
                    tinsert(target, id)
                end
                if count > 10 then
                    count = 0
                    coroutine.yield()
                end
                count = count + 1
            end
        end
    end

    count = 0
    for id, npcData in pairs(QuestieDB.npcData) do
        if npcData[QuestieDB.npcKeys.subName] == "Barber" and npcData[QuestieDB.npcKeys.spawns] then
            tinsert(townfolk["Barber"], id)
        end

        if count > 700 then
            count = 0
            coroutine.yield()
        end
        count = count + 1
    end

    local meetingStones = Townsfolk.GetMeetingStones()

    townfolk["Meeting Stones"] = {}
    for _, id in pairs(meetingStones) do
        tinsert(townfolk["Meeting Stones"], id)
    end

    -- todo: specialized trainer types (leatherworkers, engineers, etc)

    local classSpecificTownsfolk = {}
    local factionSpecificTownsfolk = {["Horde"] = {}, ["Alliance"] = {}}

    local classTrainers = Townsfolk.GetClassTrainers()
    for class, trainers in pairs(classTrainers) do
        local newTrainers = {}
        for _, trainer in pairs(trainers) do
            if QuestieDB.npcData[trainer] then
                tinsert(newTrainers, trainer)
            end
        end
        classSpecificTownsfolk[class] = {}
        classSpecificTownsfolk[class]["Class Trainer"] = newTrainers
    end

    -- These are filtered later, when the player class does not match
    classSpecificTownsfolk["HUNTER"]["Stable Master"] = townsfolkData["Stable Master"].data
    classSpecificTownsfolk["MAGE"]["Portal Trainer"] = {4165,2485,2489,5958,5957,2492,16654,16755,19340,20791,27703,27705,29156}

    factionSpecificTownsfolk["Horde"]["Spirit Healer"]  = townsfolkData["Spirit Healer"].data
    factionSpecificTownsfolk["Alliance"]["Spirit Healer"]  = townsfolkData["Spirit Healer"].data

    local allianceMailBoxes, hordeMailBoxes = Townsfolk.GetFactionSpecificMailboxes()
    factionSpecificTownsfolk["Horde"]["Mailbox"] = hordeMailBoxes
    factionSpecificTownsfolk["Alliance"]["Mailbox"] = allianceMailBoxes

    --- Set the globals
    Questie.db.global.townsfolk = townfolk
    Questie.db.global.townsfolkNeedsUpdatedGlobalVendors = true

    Questie.db.global.professionTrainers = professionTrainers
    Questie.db.global.classSpecificTownsfolk = classSpecificTownsfolk
    Questie.db.global.factionSpecificTownsfolk = factionSpecificTownsfolk
    -- The compiled items are changing. A hunter can rebuild this shared index later.
    Questie.db.global.petFoodVendorTypes = nil
end

--- Called from the startup coroutine after the compiled item database is available.
function Townsfolk.InitializePetFoodIndex(class)
    local global = Questie.db.global
    if class ~= "HUNTER" or global.petFoodVendorTypes then
        return
    end

    local itemsByCategory = {}
    for _, category in ipairs(petFoodCategories) do
        itemsByCategory[category] = {}
    end

    local count = 0
    for id in pairs(QuestieDB.ItemPointers) do
        local category = petFoodCategories[QuestieDB.QueryItemSingle(id, "foodType")]
        if category then
            tinsert(itemsByCategory[category], id)
        end
        count = count + 1
        if count == 300 then
            count = 0
            coroutine.yield()
        end
    end
    global.petFoodVendorTypes = itemsByCategory
end

function Townsfolk.PostBoot() -- post DB boot (use queries here)
    if Questie.db.global.townsfolkNeedsUpdatedGlobalVendors then
        Questie.db.global.townsfolkNeedsUpdatedGlobalVendors = nil
        -- insert item-based profession vendors
        _reformatVendors(Townsfolk:PopulateVendors({22012, 21992, 21993, 16084, 16112, 16113, 16085, 19442, 6454, 8547, 23689}), Questie.db.global.professionTrainers[professionKeys.FIRST_AID])
        _reformatVendors(Townsfolk:PopulateVendors({27532, 16082, 16083}), Questie.db.global.professionTrainers[professionKeys.FISHING])
        _reformatVendors(Townsfolk:PopulateVendors({27736, 16072, 16073}), Questie.db.global.professionTrainers[professionKeys.COOKING])
    end

    local reagents = {
        17031, 17032, 17020, -- MAGE
        17030, -- SHAMAN
        17029, 17028, -- PRIEST
        21177, 17033, -- PALADIN
        37201, -- DEATHKNIGHT
        5565, 16583, -- WARLOCK
        17034, 17026, 17035, 17021, 17038, 17036, 17037, -- DRUID
    }

    -- populate vendor IDs from db
    if #reagents > 0 then
        Questie.db.char.vendorList["Reagents"] = _reformatVendors(Townsfolk:PopulateVendors(reagents))
    end

    -- Beginning with WotLK, all poison vendors sell all ranks of poison, so Rank 1 of one poison is enough here
    local poisons = {2892}
    Questie.db.char.vendorList["Poisons"] = _reformatVendors(Townsfolk:PopulateVendors(poisons))

    Questie.db.char.vendorList["Trade Goods"] = _reformatVendors(Townsfolk:PopulateVendors({ -- item ids from wowhead for trade goods   (temporarily disabled)
        14256,12810,13463,8845,8846,4234,3713,8170,14341,4389,3357,2453,13464,
        3355,3356,3358,4371,4304,5060,2319,18256,8925,3857,10940,2321,785,4404,2692,
        2605,3372,2320,6217,2449,4399,4364,10938,18567,4382,4289,765,3466,3371,2447,2880,
        2928,4361,10647,10648,4291,4357,8924,8343,4363,2678,5173,4400,2930,4342,2325,4340,
        6261,8923,2324,2604,6260,4378,10290,17194,4341
    }))
    Questie.db.char.vendorList["Bags"] = _reformatVendors(Townsfolk:PopulateVendors({4496, 4497, 4498, 4499, 30744}))
    Questie.db.char.vendorList["Potions"] = _reformatVendors(Townsfolk:PopulateVendors({
        118, 858, 929, 1710, 3928, 13446, 18839, 22829, 32947, 33447, -- Healing Potions
        2455, 3385, 3827, 6149, 13443, 13444, 18841, 22832, 32948, 33448, -- Mana Potions
    }))
    Questie.db.char.vendorListInitialized = true
    Townsfolk:UpdatePlayerVendors()
end

function Townsfolk:BuildCharacterTownsfolk()
    local currentPlayerClass, currentPlayerFaction = _UpdatePlayerIdentity()
    local factionSpecificTownsfolk = Questie.db.global.factionSpecificTownsfolk
    local classSpecificTownsfolk = Questie.db.global.classSpecificTownsfolk
    local factionTownsfolk = factionSpecificTownsfolk and factionSpecificTownsfolk[currentPlayerFaction]
    local classTownsfolk = classSpecificTownsfolk and classSpecificTownsfolk[currentPlayerClass]

    if not factionTownsfolk or not classTownsfolk then
        Questie.Error("Unable to build townsfolk: player class or faction is unavailable")
        return false
    end

    playerClass = currentPlayerClass
    playerFaction = currentPlayerFaction

    local townsfolk = {}
    Questie.db.char.vendorList = {}
    Questie.db.char.vendorListInitialized = nil

    for key, npcs in pairs(factionTownsfolk) do
        townsfolk[key] = npcs
    end

    for key, npcs in pairs(classTownsfolk) do
        townsfolk[key] = npcs
    end

    Questie.db.char.townsfolk = townsfolk
    Questie.db.char.townsfolkClass = playerClass
    return true
end

local function _SetVendorList(key, vendors)
    local vendorList = Questie.db.char.vendorList
    local previous = vendorList[key]
    local updated = _reformatVendors(vendors)
    if previous and #previous == #updated then
        local same = true
        for _, id in ipairs(previous) do
            if not vendors[id] then
                same = false
                break
            end
        end
        if same then return end
    end
    vendorList[key] = updated
end

local function _UpdatePetDiet(stableChanged)
    if stableChanged then canReadStableDiet = true end

    local _, isHunterPet = HasPetUI()
    local names, level
    if isHunterPet and UnitExists("pet") then
        names, level = {GetPetFoodTypes()}, UnitLevel("pet")
    elseif canReadStableDiet then
        -- Slot zero is the current pet on the original Wrath client.
        local _, _, stableLevel = GetStablePetInfo(0)
        names, level = {GetStablePetFoodTypes(0)}, stableLevel
    end
    if not names or type(level) ~= "number" or level <= 0 then return end

    local knownTypes = {}
    for _, name in ipairs(names) do
        local foodType = petFoodTypeByName[name]
        if foodType then knownTypes[foodType] = true end
    end
    local diet = {}
    for foodType, category in ipairs(petFoodCategories) do
        if knownTypes[foodType] then diet[#diet + 1] = category end
    end
    if #diet > 0 then
        lastPetDiet, lastPetLevel = diet, level
        if isHunterPet then canReadStableDiet = false end
    end
end

local function _UpdatePetFood(stableChanged)
    local itemsByCategory = Questie.db.global.petFoodVendorTypes
    if not itemsByCategory then return end
    _UpdatePetDiet(stableChanged)

    local vendorList = Questie.db.char.vendorList
    local dietKey = lastPetDiet and table.concat(lastPetDiet, ",")
    local playerLevel = QuestiePlayer.GetPlayerLevel() or 0
    if petFoodVendorList == vendorList and petFoodDiet == dietKey
        and petFoodLevel == lastPetLevel and petFoodPlayerLevel == playerLevel then return end

    local eligible = {}
    for _, key in ipairs(lastPetDiet or {}) do
        for _, itemId in ipairs(itemsByCategory[key] or {}) do
            local itemLevel = QuestieDB.QueryItemSingle(itemId, "itemLevel")
            local requiredLevel = QuestieDB.QueryItemSingle(itemId, "requiredLevel") or 0
            -- AzerothCore's Feed Pet rejects food more than 14 item levels below the pet.
            if itemLevel and itemLevel + 14 >= lastPetLevel and requiredLevel <= playerLevel then
                eligible[#eligible + 1] = itemId
            end
        end
    end
    _SetVendorList("Pet Food", Townsfolk:PopulateVendors(eligible))
    petFoodVendorList, petFoodDiet, petFoodLevel, petFoodPlayerLevel = vendorList, dietKey, lastPetLevel, playerLevel
end

local function _UpdateAmmoVendors()
    _SetVendorList("Ammo", Townsfolk:PopulateVendors({11285,3030,19316,2515,2512,11284,19317,2519,2516,3033,28056,28053,28061,28060}, {}, true))
end

local function _UpdateFoodDrink()
    local drink = {159,8766,1179,1708,1645,1205,17404,19300,19299,27860,28399,29395,29454,33042,32453,32455} -- water item ids
    local food = { -- food item ids (from wowhead)
        8932,4536,8952,19301,13724,8953,3927,11109,8957,4608,4599,4593,4592,117,3770,3771,4539,8950,8948,7228,
        2287,4601,422,16166,4537,4602,4542,4594,1707,4540,414,4538,4607,17119,19225,2070,21552,787,4544,18632,16167,4606,16170,
        4541,4605,17408,17406,11444,21033,22324,18635,21030,17407,19305,18633,4604,21031,16168,19306,16169,19304,17344,19224,19223,
        27857,27854,20857,27858,27856,29448,27855,29451,30355,28486,29450,29393,29394,29449,29452
    }

    _SetVendorList("Food", Townsfolk:PopulateVendors(food, {}, true))
    _SetVendorList("Drink", Townsfolk:PopulateVendors(drink, {}, true))
end

function Townsfolk:UpdatePlayerVendors(petOnly, stableChanged)
    if not Questie.db.char.vendorListInitialized then
        return
    end

    _UpdatePlayerIdentity()
    if not petOnly then
        _UpdateFoodDrink()
        _UpdateAmmoVendors()
    end
    if playerClass == "HUNTER" then
        _UpdatePetFood(stableChanged)
    end
end

function Townsfolk:IsVendorCategory(key)
    return playerVendorKeys[key] == true
end

function Townsfolk:EnsureVendorDataInitialized()
    if Questie.db.char.vendorListInitialized then
        if not Questie.db.char.vendorList["Ammo"] then
            Townsfolk:UpdatePlayerVendors()
        elseif _UpdatePlayerIdentity() == "HUNTER" then
            _UpdatePetFood()
        end
        return
    end

    Townsfolk.PostBoot()
end

function Townsfolk:PopulateVendors(itemList, existingTable, restrictLevel)
    _UpdatePlayerIdentity()
    local factionKey = playerFaction == "Alliance" and "A" or "H"
    local tbl = existingTable or {}
    -- Create a cache to minimize db calls
    local factionCache = {}
    local flagCache = {}

    local playerLevel = restrictLevel and (QuestiePlayer.GetPlayerLevel() or 0) or 0
    for _, id in pairs(itemList) do
        --print(id)
        local valid = true
        if restrictLevel then
            local requiredLevel = QuestieDB.QueryItemSingle(id, "requiredLevel")
            valid = (not requiredLevel) or (requiredLevel and requiredLevel <= playerLevel and requiredLevel >= playerLevel - 20)
        end
        if valid then
            local vendors = QuestieDB.QueryItemSingle(id, "vendors")
            if vendors then
                for i=1, #vendors do
                    local vendorId = vendors[i]
                    --print(vendorId)
                    local friendlyToFaction = factionCache[vendorId] or QuestieDB.QueryNPCSingle(vendorId, "friendlyToFaction")
                    if not factionCache[vendorId] then
                        factionCache[vendorId] = friendlyToFaction
                    end
                    if (not friendlyToFaction) or friendlyToFaction == "AH" or friendlyToFaction == factionKey then
                        local flags = flagCache[vendorId] or QuestieDB.QueryNPCSingle(vendorId, "npcFlags")
                        if not flagCache[vendorId] then
                            flagCache[vendorId] = flags
                        end
                        if bitband(flags, QuestieDB.npcFlags.VENDOR) == QuestieDB.npcFlags.VENDOR then
                            tbl[vendorId] = true
                        end
                    end
                end
            end
        end
    end
    return tbl
end

---@return number[], number[] -- Returns two lists of mailbox IDs, one for Alliance and one for Horde
function Townsfolk.GetFactionSpecificMailboxes()
    local allianceMailBoxes = {}
    local hordeMailBoxes = {}

    local mailboxes = Townsfolk.GetMailboxes()
    for i=1, #mailboxes do
        local id = mailboxes[i]
        if QuestieDB.objectData[id] then
            local factionID = QuestieDB.objectData[id][QuestieDB.objectKeys.factionID]

            if factionID == 0 then
                tinsert(hordeMailBoxes, id)
                tinsert(allianceMailBoxes, id)
            elseif QuestieDB.factionTemplate[factionID] and bitband(QuestieDB.factionTemplate[factionID], 12) == 0 and bitband(QuestieDB.factionTemplate[factionID], 10) == 0 then
                tinsert(hordeMailBoxes, id)
                tinsert(allianceMailBoxes, id)
            elseif QuestieDB.factionTemplate[factionID] and bitband(QuestieDB.factionTemplate[factionID], 12) == 0 then
                tinsert(hordeMailBoxes, id)
            elseif QuestieDB.factionTemplate[factionID] and bitband(QuestieDB.factionTemplate[factionID], 10) == 0 then
                tinsert(allianceMailBoxes, id)
            else
                tinsert(hordeMailBoxes, id)
                tinsert(allianceMailBoxes, id)
            end
        else
            Questie.Debug(Questie.DEBUG_DEVELOP, "Missing mailbox:", tostring(id))
        end
    end

    return allianceMailBoxes, hordeMailBoxes
end

---@class QuestieEventQuests
local QuestieEventQuests = QuestieLoader:CreateModule("QuestieEventQuests")

local WINTER_VEIL_GIFTS_EVENT_ID = 52
local NEW_YEAR_EVENT_ID = 6

-- Stock AzerothCore game_event rows, anchored in 2021. Only the operator
-- needs Winter Veil (2) to spawn. Event 52 spawns the presents directly.
QuestieEventQuests.winterSchedules = {
    [NEW_YEAR_EVENT_ID] = {month = 1, day = 1, hour = 7, durationMinutes = 120, requiresWinterVeil = true},
    [WINTER_VEIL_GIFTS_EVENT_ID] = {month = 12, day = 25, hour = 6, durationMinutes = 11700},
}

-- Each row contains the event name, quest ID, optional start and end dates (day/month),
-- and an optional AzerothCore event ID.
function QuestieEventQuests:Load()
    return {
        -- Brewfest
        {"Brewfest", 11117}, -- Catch the Wild Wolpertinger!
        {"Brewfest", 11118}, -- Pink Elekks On Parade
        {"Brewfest", 11120}, -- Pink Elekks On Parade
        {"Brewfest", 11122}, -- There and Back Again
        {"Brewfest", 11293}, -- Bark for the Barleybrews!
        {"Brewfest", 11294}, -- Bark for the Thunderbrews!
        {"Brewfest", 11318}, -- Now This is Ram Racing... Almost.
        {"Brewfest", 11407}, -- Bark for Drohn's Distillery!
        {"Brewfest", 11408}, -- Bark for T'chali's Voodoo Brewery!
        {"Brewfest", 11409}, -- Now This is Ram Racing... Almost.
        {"Brewfest", 11412}, -- There and Back Again
        {"Brewfest", 11431}, -- Catch the Wild Wolpertinger!
        {"Brewfest", 11441}, -- Brewfest!
        {"Brewfest", 11442}, -- Welcome to Brewfest!
        {"Brewfest", 11446}, -- Brewfest!
        {"Brewfest", 11447}, -- Welcome to Brewfest!
        {"Brewfest", 12020}, -- This One Time, When I Was Drunk...
        {"Brewfest", 12022}, -- Chug and Chuck!
        {"Brewfest", 12062}, -- Insult Coren Direbrew
        {"Brewfest", 12191}, -- Chug and Chuck!
        {"Brewfest", 12192}, -- This One Time, When I Was Drunk...
        {"Brewfest", 12318}, -- Save Brewfest!
        {"Brewfest", 12420}, -- Brew of the Month Club
        {"Brewfest", 12421}, -- Brew of the Month Club
        {"Brewfest", 12491}, -- Direbrew's Dire Brew
        {"Brewfest", 12492}, -- Direbrew's Dire Brew
        {"Brewfest", 13931}, -- Another Year, Another Souvenir.
        {"Brewfest", 13932}, -- Another Year, Another Souvenir.

        -- Children's Week
        {"Children's Week", 171}, -- A Warden of the Alliance
        {"Children's Week", 172}, -- Children's Week
        {"Children's Week", 558}, -- Jaina's Autograph
        {"Children's Week", 910}, -- Down at the Docks
        {"Children's Week", 911}, -- Gateway to the Frontier
        {"Children's Week", 915}, -- You Scream, I Scream...
        {"Children's Week", 925}, -- Cairne's Hoofprint
        {"Children's Week", 1468}, -- Children's Week
        {"Children's Week", 1479}, -- The Bough of the Eternals
        {"Children's Week", 1558}, -- The Stonewrought Dam
        {"Children's Week", 1687}, -- Spooky Lighthouse
        {"Children's Week", 1800}, -- Lordaeron Throne Room
        {"Children's Week", 4822}, -- You Scream, I Scream...
        {"Children's Week", 5502}, -- A Warden of the Horde
        {"Children's Week", 10942}, -- Children's Week
        {"Children's Week", 10943}, -- Children's Week
        {"Children's Week", 10945}, -- Hch'uu and the Mushroom People
        {"Children's Week", 10950}, -- Auchindoun and the Ring of Observance
        {"Children's Week", 10951}, -- A Trip to the Dark Portal
        {"Children's Week", 10952}, -- A Trip to the Dark Portal
        {"Children's Week", 10953}, -- Visit the Throne of the Elements
        {"Children's Week", 10954}, -- Jheel is at Aeris Landing!
        {"Children's Week", 10956}, -- The Seat of the Naaru
        {"Children's Week", 10962}, -- Time to Visit the Caverns
        {"Children's Week", 10963}, -- Time to Visit the Caverns
        {"Children's Week", 10966}, -- Back to the Orphanage
        {"Children's Week", 10967}, -- Back to the Orphanage
        {"Children's Week", 10968}, -- Call on the Farseer
        {"Children's Week", 11975}, -- Now, When I Grow Up...
        {"Children's Week", 13926}, -- Little Orphan Roo Of The Oracles
        {"Children's Week", 13927}, -- Little Orphan Kekek Of The Wolvar
        {"Children's Week", 13929}, -- The Biggest Tree Ever!
        {"Children's Week", 13930}, -- Home Of The Bear-Men
        {"Children's Week", 13933}, -- The Bronze Dragonshrine
        {"Children's Week", 13934}, -- The Bronze Dragonshrine
        {"Children's Week", 13937}, -- A Trip To The Wonderworks
        {"Children's Week", 13938}, -- A Visit To The Wonderworks
        {"Children's Week", 13950}, -- Playmates!
        {"Children's Week", 13951}, -- Playmates!
        {"Children's Week", 13954}, -- The Dragon Queen
        {"Children's Week", 13955}, -- The Dragon Queen
        {"Children's Week", 13956}, -- Meeting a Great One
        {"Children's Week", 13957}, -- The Mighty Hemet Nesingwary
        {"Children's Week", 13959}, -- Back To The Orphanage
        {"Children's Week", 13960}, -- Back To The Orphanage

        -- Darkmoon Faire
        {"Darkmoon Faire", 7881}, -- Carnival Boots
        {"Darkmoon Faire", 7882}, -- Carnival Jerkins
        {"Darkmoon Faire", 7883}, -- The World's Largest Gnome!
        {"Darkmoon Faire", 7884}, -- Crocolisk Boy and the Bearded Murloc
        {"Darkmoon Faire", 7885}, -- Armor Kits
        {"Darkmoon Faire", 7889}, -- Coarse Weightstone
        {"Darkmoon Faire", 7890}, -- Heavy Grinding Stone
        {"Darkmoon Faire", 7891}, -- Green Iron Bracers
        {"Darkmoon Faire", 7892}, -- Big Black Mace
        {"Darkmoon Faire", 7893}, -- Rituals of Strength
        {"Darkmoon Faire", 7894}, -- Copper Modulator
        {"Darkmoon Faire", 7895}, -- Whirring Bronze Gizmo
        {"Darkmoon Faire", 7896}, -- Green Fireworks
        {"Darkmoon Faire", 7897}, -- Mechanical Repair Kits
        {"Darkmoon Faire", 7898}, -- Thorium Widget
        {"Darkmoon Faire", 7899}, -- Small Furry Paws
        {"Darkmoon Faire", 7900}, -- Torn Bear Pelts
        {"Darkmoon Faire", 7901}, -- Soft Bushy Tails
        {"Darkmoon Faire", 7902}, -- Vibrant Plumes
        {"Darkmoon Faire", 7903}, -- Evil Bat Eyes
        {"Darkmoon Faire", 7907}, -- Darkmoon Beast Deck
        {"Darkmoon Faire", 7927}, -- Darkmoon Portals Deck
        {"Darkmoon Faire", 7928}, -- Darkmoon Warlords Deck
        {"Darkmoon Faire", 7929}, -- Darkmoon Elementals Deck
        {"Darkmoon Faire", 7930}, -- 5 Tickets - Darkmoon Flower
        {"Darkmoon Faire", 7931}, -- 5 Tickets - Minor Darkmoon Prize
        {"Darkmoon Faire", 7932}, -- 12 Tickets - Lesser Darkmoon Prize
        {"Darkmoon Faire", 7933}, -- 40 Tickets - Greater Darkmoon Prize
        {"Darkmoon Faire", 7934}, -- 50 Tickets - Darkmoon Storage Box
        {"Darkmoon Faire", 7935}, -- 10 Tickets - Last Month's Mutton
        {"Darkmoon Faire", 7936}, -- 50 Tickets - Last Year's Mutton
        {"Darkmoon Faire", 7937}, -- Your Fortune Awaits You...
        {"Darkmoon Faire", 7938}, -- Your Fortune Awaits You...
        {"Darkmoon Faire", 7939}, -- More Dense Grinding Stones
        {"Darkmoon Faire", 7940}, -- 1200 Tickets - Orb of the Darkmoon
        {"Darkmoon Faire", 7941}, -- More Armor Kits
        {"Darkmoon Faire", 7942}, -- More Thorium Widgets
        {"Darkmoon Faire", 7943}, -- More Bat Eyes
        {"Darkmoon Faire", 7944}, -- Your Fortune Awaits You...
        {"Darkmoon Faire", 7945}, -- Your Fortune Awaits You...
        {"Darkmoon Faire", 7946}, -- Spawn of Jubjub
        {"Darkmoon Faire", 7981}, -- 1200 Tickets - Amulet of the Darkmoon
        {"Darkmoon Faire", 8222}, -- Glowing Scorpid Blood
        {"Darkmoon Faire", 8223}, -- More Glowing Scorpid Blood
        {"Darkmoon Faire", 9249}, -- 40 Tickets - Schematic: Steam Tonk Controller
        {"Darkmoon Faire", 10938}, -- Darkmoon Blessings Deck
        {"Darkmoon Faire", 10939}, -- Darkmoon Storms Deck
        {"Darkmoon Faire", 10940}, -- Darkmoon Furies Deck
        {"Darkmoon Faire", 10941}, -- Darkmoon Lunacy Deck
        {"Darkmoon Faire", 13324}, -- Darkmoon Prisms Deck
        {"Darkmoon Faire", 13325}, -- Darkmoon Chaos Deck
        {"Darkmoon Faire", 13326}, -- Darkmoon Nobles Deck
        {"Darkmoon Faire", 13327}, -- Darkmoon Undeath Deck

        -- Day of the Dead
        {"Day of the Dead", 13952}, -- The Grateful Dead -- Human
        {"Day of the Dead", 14166}, -- The Grateful Dead -- Dalaran
        {"Day of the Dead", 14167}, -- The Grateful Dead -- Dwarf
        {"Day of the Dead", 14168}, -- The Grateful Dead -- Gnome
        {"Day of the Dead", 14169}, -- The Grateful Dead -- Draenei
        {"Day of the Dead", 14170}, -- The Grateful Dead -- Night Elf
        {"Day of the Dead", 14171}, -- The Grateful Dead -- Blood Elf
        {"Day of the Dead", 14172}, -- The Grateful Dead -- Shattrath Aldor
        {"Day of the Dead", 14173}, -- The Grateful Dead -- Shattrath Scryer
        {"Day of the Dead", 14174}, -- The Grateful Dead -- Undead
        {"Day of the Dead", 14175}, -- The Grateful Dead -- Orc
        {"Day of the Dead", 14176}, -- The Grateful Dead -- Tauren
        {"Day of the Dead", 14177}, -- The Grateful Dead -- Troll

        -- Hallow's End
        {"Hallow's End", 1657}, -- Stinking Up Southshore
        {"Hallow's End", 1658}, -- Crashing the Wickerman Festival
        {"Hallow's End", 8311}, -- Hallow's End Treats for Jesper!
        {"Hallow's End", 8312}, -- Hallow's End Treats for Spoops!
        {"Hallow's End", 8322}, -- Rotten Eggs
        {"Hallow's End", 8353}, -- Chicken Clucking for a Mint
        {"Hallow's End", 8354}, -- Chicken Clucking for a Mint
        {"Hallow's End", 8355}, -- Incoming Gumdrop
        {"Hallow's End", 8356}, -- Flexing for Nougat
        {"Hallow's End", 8357}, -- Dancing for Marzipan
        {"Hallow's End", 8358}, -- Incoming Gumdrop
        {"Hallow's End", 8359}, -- Flexing for Nougat
        {"Hallow's End", 8360}, -- Dancing for Marzipan
        {"Hallow's End", 8373}, -- The Power of Pine
        {"Hallow's End", 8409}, -- Ruined Kegs
        {"Hallow's End", 11131}, -- Stop the Fires!
        {"Hallow's End", 11135}, -- The Headless Horseman
        {"Hallow's End", 11219}, -- Stop the Fires!
        {"Hallow's End", 11220}, -- The Headless Horseman
        {"Hallow's End", 11242}, -- Free at Last!
        {"Hallow's End", 11356}, -- Costumed Orphan Matron
        {"Hallow's End", 11357}, -- Masked Orphan Matron
        {"Hallow's End", 11360}, -- Fire Brigade Practice
        {"Hallow's End", 11361}, -- Fire Training
        {"Hallow's End", 11403}, -- Free at Last!
        {"Hallow's End", 11439}, -- Fire Brigade Practice
        {"Hallow's End", 11440}, -- Fire Brigade Practice
        {"Hallow's End", 11449}, -- Fire Training
        {"Hallow's End", 11450}, -- Fire Training
        {"Hallow's End", 12133}, -- Smash the Pumpkin
        {"Hallow's End", 12135}, -- Let the Fires Come!
        {"Hallow's End", 12139}, -- Let the Fires Come!
        {"Hallow's End", 12155}, -- Smash the Pumpkin
        {"Hallow's End", 12286}, -- Candy Bucket
        {"Hallow's End", 12331}, -- Candy Bucket
        {"Hallow's End", 12332}, -- Candy Bucket
        {"Hallow's End", 12333}, -- Candy Bucket
        {"Hallow's End", 12334}, -- Candy Bucket
        {"Hallow's End", 12335}, -- Candy Bucket
        {"Hallow's End", 12336}, -- Candy Bucket
        {"Hallow's End", 12337}, -- Candy Bucket
        {"Hallow's End", 12338}, -- Candy Bucket
        {"Hallow's End", 12339}, -- Candy Bucket
        {"Hallow's End", 12340}, -- Candy Bucket
        {"Hallow's End", 12341}, -- Candy Bucket
        {"Hallow's End", 12342}, -- Candy Bucket
        {"Hallow's End", 12343}, -- Candy Bucket
        {"Hallow's End", 12344}, -- Candy Bucket
        {"Hallow's End", 12345}, -- Candy Bucket
        {"Hallow's End", 12346}, -- Candy Bucket
        {"Hallow's End", 12347}, -- Candy Bucket
        {"Hallow's End", 12348}, -- Candy Bucket
        {"Hallow's End", 12349}, -- Candy Bucket
        {"Hallow's End", 12350}, -- Candy Bucket
        {"Hallow's End", 12351}, -- Candy Bucket
        {"Hallow's End", 12352}, -- Candy Bucket
        {"Hallow's End", 12353}, -- Candy Bucket
        {"Hallow's End", 12354}, -- Candy Bucket
        {"Hallow's End", 12355}, -- Candy Bucket
        {"Hallow's End", 12356}, -- Candy Bucket
        {"Hallow's End", 12357}, -- Candy Bucket
        {"Hallow's End", 12358}, -- Candy Bucket
        {"Hallow's End", 12359}, -- Candy Bucket
        {"Hallow's End", 12360}, -- Candy Bucket
        {"Hallow's End", 12361}, -- Candy Bucket
        {"Hallow's End", 12362}, -- Candy Bucket
        {"Hallow's End", 12363}, -- Candy Bucket
        {"Hallow's End", 12364}, -- Candy Bucket
        {"Hallow's End", 12365}, -- Candy Bucket
        {"Hallow's End", 12366}, -- Candy Bucket
        {"Hallow's End", 12367}, -- Candy Bucket
        {"Hallow's End", 12368}, -- Candy Bucket
        {"Hallow's End", 12369}, -- Candy Bucket
        {"Hallow's End", 12370}, -- Candy Bucket
        {"Hallow's End", 12371}, -- Candy Bucket
        {"Hallow's End", 12373}, -- Candy Bucket
        {"Hallow's End", 12374}, -- Candy Bucket
        {"Hallow's End", 12375}, -- Candy Bucket
        {"Hallow's End", 12376}, -- Candy Bucket
        {"Hallow's End", 12377}, -- Candy Bucket
        {"Hallow's End", 12378}, -- Candy Bucket
        {"Hallow's End", 12379}, -- Candy Bucket
        {"Hallow's End", 12380}, -- Candy Bucket
        {"Hallow's End", 12381}, -- Candy Bucket
        {"Hallow's End", 12382}, -- Candy Bucket
        {"Hallow's End", 12383}, -- Candy Bucket
        {"Hallow's End", 12384}, -- Candy Bucket
        {"Hallow's End", 12385}, -- Candy Bucket
        {"Hallow's End", 12386}, -- Candy Bucket
        {"Hallow's End", 12387}, -- Candy Bucket
        {"Hallow's End", 12388}, -- Candy Bucket
        {"Hallow's End", 12389}, -- Candy Bucket
        {"Hallow's End", 12390}, -- Candy Bucket
        {"Hallow's End", 12391}, -- Candy Bucket
        {"Hallow's End", 12392}, -- Candy Bucket
        {"Hallow's End", 12393}, -- Candy Bucket
        {"Hallow's End", 12394}, -- Candy Bucket
        {"Hallow's End", 12395}, -- Candy Bucket
        {"Hallow's End", 12396}, -- Candy Bucket
        {"Hallow's End", 12397}, -- Candy Bucket
        {"Hallow's End", 12398}, -- Candy Bucket
        {"Hallow's End", 12399}, -- Candy Bucket
        {"Hallow's End", 12400}, -- Candy Bucket
        {"Hallow's End", 12401}, -- Candy Bucket
        {"Hallow's End", 12402}, -- Candy Bucket
        {"Hallow's End", 12403}, -- Candy Bucket
        {"Hallow's End", 12404}, -- Candy Bucket
        {"Hallow's End", 12406}, -- Candy Bucket
        {"Hallow's End", 12407}, -- Candy Bucket
        {"Hallow's End", 12408}, -- Candy Bucket
        {"Hallow's End", 12409}, -- Candy Bucket
        {"Hallow's End", 12940}, -- Candy Bucket
        {"Hallow's End", 12941}, -- Candy Bucket
        {"Hallow's End", 12944}, -- Candy Bucket
        {"Hallow's End", 12945}, -- Candy Bucket
        {"Hallow's End", 12946}, -- Candy Bucket
        {"Hallow's End", 12947}, -- Candy Bucket
        {"Hallow's End", 12950}, -- Candy Bucket
        {"Hallow's End", 13433}, -- Candy Bucket
        {"Hallow's End", 13434}, -- Candy Bucket
        {"Hallow's End", 13435}, -- Candy Bucket
        {"Hallow's End", 13436}, -- Candy Bucket
        {"Hallow's End", 13437}, -- Candy Bucket
        {"Hallow's End", 13438}, -- Candy Bucket
        {"Hallow's End", 13439}, -- Candy Bucket
        {"Hallow's End", 13448}, -- Candy Bucket
        {"Hallow's End", 13452}, -- Candy Bucket
        {"Hallow's End", 13456}, -- Candy Bucket
        {"Hallow's End", 13459}, -- Candy Bucket
        {"Hallow's End", 13460}, -- Candy Bucket
        {"Hallow's End", 13461}, -- Candy Bucket
        {"Hallow's End", 13462}, -- Candy Bucket
        {"Hallow's End", 13463}, -- Candy Bucket
        {"Hallow's End", 13464}, -- Candy Bucket
        {"Hallow's End", 13465}, -- Candy Bucket
        {"Hallow's End", 13466}, -- Candy Bucket
        {"Hallow's End", 13467}, -- Candy Bucket
        {"Hallow's End", 13468}, -- Candy Bucket
        {"Hallow's End", 13469}, -- Candy Bucket
        {"Hallow's End", 13470}, -- Candy Bucket
        {"Hallow's End", 13471}, -- Candy Bucket
        {"Hallow's End", 13472}, -- Candy Bucket
        {"Hallow's End", 13473}, -- Candy Bucket
        {"Hallow's End", 13474}, -- Candy Bucket
        {"Hallow's End", 13501}, -- Candy Bucket
        {"Hallow's End", 13548}, -- Candy Bucket

        -- Harvest Festival
        {"Harvest Festival", 8149}, -- Honoring a Hero
        {"Harvest Festival", 8150}, -- Honoring a Hero

        -- Kalu'ak Fishing Derby
        {"Kalu'ak Fishing Derby", 24803}, -- Kalu'ak Fishing Derby
        {"Kalu'ak Fishing Derby", 24806}, -- Better Luck Next Time

        -- Love is in the Air
        {"Love is in the Air", 14483}, -- Something is in the Air (and it Ain't Love)
        {"Love is in the Air", 14488}, -- You've Been Served
        {"Love is in the Air", 24536}, -- Something Stinks
        {"Love is in the Air", 24541}, -- Pilfering Perfume
        {"Love is in the Air", 24576}, -- A Friendly Chat...
        {"Love is in the Air", 24597}, -- A Gift for the King of Stormwind
        {"Love is in the Air", 24609}, -- A Gift for the Lord of Ironforge
        {"Love is in the Air", 24610}, -- A Gift for the High Priestess of Elune
        {"Love is in the Air", 24611}, -- A Gift for the Prophet
        {"Love is in the Air", 24612}, -- A Gift for the Warchief
        {"Love is in the Air", 24613}, -- A Gift for the Banshee Queen
        {"Love is in the Air", 24614}, -- A Gift for the High Chieftain
        {"Love is in the Air", 24615}, -- A Gift for the Regent Lord of Quel'Thalas
        {"Love is in the Air", 24629}, -- A Perfect Puff of Perfume
        {"Love is in the Air", 24635}, -- A Cloudlet of Classy Cologne
        {"Love is in the Air", 24636}, -- Bonbon Blitz
        -- Generated level requirements select the appropriate Crushing the Crown daily.
        {"Love is in the Air", 24638}, -- Crushing the Crown (Durotar)
        {"Love is in the Air", 24645}, -- Crushing the Crown (Ambermill)
        {"Love is in the Air", 24647}, -- Crushing the Crown (Hillsbrad H)
        {"Love is in the Air", 24648}, -- Crushing the Crown (Theramore H)
        {"Love is in the Air", 24649}, -- Crushing the Crown (Aerie Peak H)
        {"Love is in the Air", 24650}, -- Crushing the Crown (Everlook H)
        {"Love is in the Air", 24651}, -- Crushing the Crown (Shattrath H)
        {"Love is in the Air", 24652}, -- Crushing the Crown (Crystalsong H)
        {"Love is in the Air", 24655}, -- Something Stinks
        {"Love is in the Air", 24656}, -- Pilfering Perfume
        {"Love is in the Air", 24657}, -- A Friendly Chat...
        {"Love is in the Air", 24658}, -- Crushing the Crown (Elwynn)
        {"Love is in the Air", 24659}, -- Crushing the Crown (Darkshore)
        {"Love is in the Air", 24660}, -- Crushing the Crown (Hillsbrad A)
        {"Love is in the Air", 24662}, -- Crushing the Crown (Theramore A)
        {"Love is in the Air", 24663}, -- Crushing the Crown (Aerie Peak A)
        {"Love is in the Air", 24664}, -- Crushing the Crown (Everlook A)
        {"Love is in the Air", 24665}, -- Crushing the Crown (Shattrath A)
        {"Love is in the Air", 24666}, -- Crushing the Crown (Crystalsong A)
        {"Love is in the Air", 24745}, -- Something is in the Air (and it Ain't Love)
        -- Breadcrumbs for You've Been Served (14488).
        {"Love is in the Air", 24792}, -- Man on the Inside
        {"Love is in the Air", 24793}, -- Man on the Inside
        {"Love is in the Air", 24804}, -- Uncommon Scents
        {"Love is in the Air", 24805}, -- Uncommon Scents
        {"Love is in the Air", 24848}, -- Fireworks At The Gilded Rose
        {"Love is in the Air", 24849}, -- Hot On The Trail
        {"Love is in the Air", 24850}, -- Snivel's Sweetheart
        {"Love is in the Air", 24851}, -- Hot On The Trail

        -- Lunar Festival
        {"Lunar Festival", 8619}, -- Morndeep the Elder
        {"Lunar Festival", 8635}, -- Splitrock the Elder
        {"Lunar Festival", 8636}, -- Rumblerock the Elder
        {"Lunar Festival", 8642}, -- Silvervein the Elder
        {"Lunar Festival", 8643}, -- Highpeak the Elder
        {"Lunar Festival", 8644}, -- Stonefort the Elder
        {"Lunar Festival", 8645}, -- Obsidian the Elder
        {"Lunar Festival", 8646}, -- Hammershout the Elder
        {"Lunar Festival", 8647}, -- Bellowrage the Elder
        {"Lunar Festival", 8648}, -- Darkcore the Elder
        {"Lunar Festival", 8649}, -- Stormbrow the Elder
        {"Lunar Festival", 8650}, -- Snowcrown the Elder
        {"Lunar Festival", 8651}, -- Ironband the Elder
        {"Lunar Festival", 8652}, -- Graveborn the Elder
        {"Lunar Festival", 8653}, -- Goldwell the Elder
        {"Lunar Festival", 8654}, -- Primestone the Elder
        {"Lunar Festival", 8670}, -- Runetotem the Elder
        {"Lunar Festival", 8671}, -- Ragetotem the Elder
        {"Lunar Festival", 8672}, -- Stonespire the Elder
        {"Lunar Festival", 8673}, -- Bloodhoof the Elder
        {"Lunar Festival", 8674}, -- Winterhoof the Elder
        {"Lunar Festival", 8675}, -- Skychaser the Elder
        {"Lunar Festival", 8676}, -- Wildmane the Elder
        {"Lunar Festival", 8677}, -- Darkhorn the Elder
        {"Lunar Festival", 8678}, -- Wheathoof the Elder
        {"Lunar Festival", 8679}, -- Grimtotem the Elder
        {"Lunar Festival", 8680}, -- Windtotem the Elder
        {"Lunar Festival", 8681}, -- Thunderhorn the Elder
        {"Lunar Festival", 8682}, -- Skyseer the Elder
        {"Lunar Festival", 8683}, -- Dawnstrider the Elder
        {"Lunar Festival", 8684}, -- Dreamseer the Elder
        {"Lunar Festival", 8685}, -- Mistwalker the Elder
        {"Lunar Festival", 8686}, -- High Mountain the Elder
        {"Lunar Festival", 8688}, -- Windrun the Elder
        {"Lunar Festival", 8713}, -- Starsong the Elder
        {"Lunar Festival", 8714}, -- Moonstrike the Elder
        {"Lunar Festival", 8715}, -- Bladeleaf the Elder
        {"Lunar Festival", 8716}, -- Starglade the Elder
        {"Lunar Festival", 8717}, -- Moonwarden the Elder
        {"Lunar Festival", 8718}, -- Bladeswift the Elder
        {"Lunar Festival", 8719}, -- Bladesing the Elder
        {"Lunar Festival", 8720}, -- Skygleam the Elder
        {"Lunar Festival", 8721}, -- Starweave the Elder
        {"Lunar Festival", 8722}, -- Meadowrun the Elder
        {"Lunar Festival", 8723}, -- Nightwind the Elder
        {"Lunar Festival", 8724}, -- Morningdew the Elder
        {"Lunar Festival", 8725}, -- Riversong the Elder
        {"Lunar Festival", 8726}, -- Brightspear the Elder
        {"Lunar Festival", 8727}, -- Farwhisper the Elder
        {"Lunar Festival", 8866}, -- Bronzebeard the Elder
        {"Lunar Festival", 8867}, -- Lunar Fireworks
        {"Lunar Festival", 8868}, -- Elune's Blessing
        {"Lunar Festival", 8870}, -- The Lunar Festival
        {"Lunar Festival", 8871}, -- The Lunar Festival
        {"Lunar Festival", 8872}, -- The Lunar Festival
        {"Lunar Festival", 8873}, -- The Lunar Festival
        {"Lunar Festival", 8874}, -- The Lunar Festival
        {"Lunar Festival", 8875}, -- The Lunar Festival
        {"Lunar Festival", 8883}, -- Valadar Starsong
        {"Lunar Festival", 13012}, -- Sardis the Elder
        {"Lunar Festival", 13013}, -- Beldak the Elder
        {"Lunar Festival", 13014}, -- Morthie the Elder
        {"Lunar Festival", 13015}, -- Fargal the Elder
        {"Lunar Festival", 13016}, -- Northal the Elder
        {"Lunar Festival", 13017}, -- Jarten the Elder
        {"Lunar Festival", 13018}, -- Sandrene the Elder
        {"Lunar Festival", 13019}, -- Thoim the Elder
        {"Lunar Festival", 13020}, -- Stonebeard the Elder
        {"Lunar Festival", 13021}, -- Igasho the Elder
        {"Lunar Festival", 13022}, -- Nurgen the Elder
        {"Lunar Festival", 13023}, -- Kilias the Elder
        {"Lunar Festival", 13024}, -- Wanikaya the Elder
        {"Lunar Festival", 13025}, -- Lunaro the Elder
        {"Lunar Festival", 13026}, -- Bluewolf the Elder
        {"Lunar Festival", 13027}, -- Tauros the Elder
        {"Lunar Festival", 13028}, -- Graymane the Elder
        {"Lunar Festival", 13029}, -- Pamuya the Elder
        {"Lunar Festival", 13030}, -- Whurain the Elder
        {"Lunar Festival", 13031}, -- Skywarden the Elder
        {"Lunar Festival", 13032}, -- Muraco the Elder
        {"Lunar Festival", 13033}, -- Arp the Elder
        {"Lunar Festival", 13065}, -- Ohanzee the Elder
        {"Lunar Festival", 13066}, -- Yurauk the Elder
        {"Lunar Festival", 13067}, -- Chogan'gada the Elder

        -- Midsummer
        {"Midsummer", 9324}, -- Stealing Orgrimmar's Flame
        {"Midsummer", 9325}, -- Stealing Thunder Bluff's Flame
        {"Midsummer", 9326}, -- Stealing the Undercity's Flame
        {"Midsummer", 9330}, -- Stealing Stormwind's Flame
        {"Midsummer", 9331}, -- Stealing Ironforge's Flame
        {"Midsummer", 9332}, -- Stealing Darnassus's Flame
        {"Midsummer", 9339}, -- A Thief's Reward
        {"Midsummer", 9365}, -- A Thief's Reward
        {"Midsummer", 11580}, -- Desecrate this Fire!
        {"Midsummer", 11581}, -- Desecrate this Fire!
        {"Midsummer", 11583}, -- Honor the Flame
        {"Midsummer", 11584}, -- Honor the Flame
        {"Midsummer", 11657}, -- Torch Catching
        {"Midsummer", 11691}, -- Summon Ahune
        {"Midsummer", 11696}, -- Ahune is Here!
        {"Midsummer", 11731}, -- Torch Tossing
        {"Midsummer", 11732}, -- Desecrate this Fire!
        {"Midsummer", 11734}, -- Desecrate this Fire!
        {"Midsummer", 11735}, -- Desecrate this Fire!
        {"Midsummer", 11736}, -- Desecrate this Fire!
        {"Midsummer", 11737}, -- Desecrate this Fire!
        {"Midsummer", 11738}, -- Desecrate this Fire!
        {"Midsummer", 11739}, -- Desecrate this Fire!
        {"Midsummer", 11740}, -- Desecrate this Fire!
        {"Midsummer", 11741}, -- Desecrate this Fire!
        {"Midsummer", 11742}, -- Desecrate this Fire!
        {"Midsummer", 11743}, -- Desecrate this Fire!
        {"Midsummer", 11744}, -- Desecrate this Fire!
        {"Midsummer", 11745}, -- Desecrate this Fire!
        {"Midsummer", 11746}, -- Desecrate this Fire!
        {"Midsummer", 11747}, -- Desecrate this Fire!
        {"Midsummer", 11748}, -- Desecrate this Fire!
        {"Midsummer", 11749}, -- Desecrate this Fire!
        {"Midsummer", 11750}, -- Desecrate this Fire!
        {"Midsummer", 11751}, -- Desecrate this Fire!
        {"Midsummer", 11752}, -- Desecrate this Fire!
        {"Midsummer", 11753}, -- Desecrate this Fire!
        {"Midsummer", 11754}, -- Desecrate this Fire!
        {"Midsummer", 11755}, -- Desecrate this Fire!
        {"Midsummer", 11756}, -- Desecrate this Fire!
        {"Midsummer", 11757}, -- Desecrate this Fire!
        {"Midsummer", 11758}, -- Desecrate this Fire!
        {"Midsummer", 11759}, -- Desecrate this Fire!
        {"Midsummer", 11760}, -- Desecrate this Fire!
        {"Midsummer", 11761}, -- Desecrate this Fire!
        {"Midsummer", 11762}, -- Desecrate this Fire!
        {"Midsummer", 11763}, -- Desecrate this Fire!
        {"Midsummer", 11764}, -- Desecrate this Fire!
        {"Midsummer", 11765}, -- Desecrate this Fire!
        {"Midsummer", 11766}, -- Desecrate this Fire!
        {"Midsummer", 11767}, -- Desecrate this Fire!
        {"Midsummer", 11768}, -- Desecrate this Fire!
        {"Midsummer", 11769}, -- Desecrate this Fire!
        {"Midsummer", 11770}, -- Desecrate this Fire!
        {"Midsummer", 11771}, -- Desecrate this Fire!
        {"Midsummer", 11772}, -- Desecrate this Fire!
        {"Midsummer", 11773}, -- Desecrate this Fire!
        {"Midsummer", 11774}, -- Desecrate this Fire!
        {"Midsummer", 11775}, -- Desecrate this Fire!
        {"Midsummer", 11776}, -- Desecrate this Fire!
        {"Midsummer", 11777}, -- Desecrate this Fire!
        {"Midsummer", 11778}, -- Desecrate this Fire!
        {"Midsummer", 11779}, -- Desecrate this Fire!
        {"Midsummer", 11780}, -- Desecrate this Fire!
        {"Midsummer", 11781}, -- Desecrate this Fire!
        {"Midsummer", 11782}, -- Desecrate this Fire!
        {"Midsummer", 11783}, -- Desecrate this Fire!
        {"Midsummer", 11784}, -- Desecrate this Fire!
        {"Midsummer", 11785}, -- Desecrate this Fire!
        {"Midsummer", 11786}, -- Desecrate this Fire!
        {"Midsummer", 11787}, -- Desecrate this Fire!
        {"Midsummer", 11799}, -- Desecrate this Fire!
        {"Midsummer", 11800}, -- Desecrate this Fire!
        {"Midsummer", 11801}, -- Desecrate this Fire!
        {"Midsummer", 11802}, -- Desecrate this Fire!
        {"Midsummer", 11803}, -- Desecrate this Fire!
        {"Midsummer", 11804}, -- Honor the Flame
        {"Midsummer", 11805}, -- Honor the Flame
        {"Midsummer", 11806}, -- Honor the Flame
        {"Midsummer", 11807}, -- Honor the Flame
        {"Midsummer", 11808}, -- Honor the Flame
        {"Midsummer", 11809}, -- Honor the Flame
        {"Midsummer", 11810}, -- Honor the Flame
        {"Midsummer", 11811}, -- Honor the Flame
        {"Midsummer", 11812}, -- Honor the Flame
        {"Midsummer", 11813}, -- Honor the Flame
        {"Midsummer", 11814}, -- Honor the Flame
        {"Midsummer", 11815}, -- Honor the Flame
        {"Midsummer", 11816}, -- Honor the Flame
        {"Midsummer", 11817}, -- Honor the Flame
        {"Midsummer", 11818}, -- Honor the Flame
        {"Midsummer", 11819}, -- Honor the Flame
        {"Midsummer", 11820}, -- Honor the Flame
        {"Midsummer", 11821}, -- Honor the Flame
        {"Midsummer", 11822}, -- Honor the Flame
        {"Midsummer", 11823}, -- Honor the Flame
        {"Midsummer", 11824}, -- Honor the Flame
        {"Midsummer", 11825}, -- Honor the Flame
        {"Midsummer", 11826}, -- Honor the Flame
        {"Midsummer", 11827}, -- Honor the Flame
        {"Midsummer", 11828}, -- Honor the Flame
        {"Midsummer", 11829}, -- Honor the Flame
        {"Midsummer", 11830}, -- Honor the Flame
        {"Midsummer", 11831}, -- Honor the Flame
        {"Midsummer", 11832}, -- Honor the Flame
        {"Midsummer", 11833}, -- Honor the Flame
        {"Midsummer", 11834}, -- Honor the Flame
        {"Midsummer", 11835}, -- Honor the Flame
        {"Midsummer", 11836}, -- Honor the Flame
        {"Midsummer", 11837}, -- Honor the Flame
        {"Midsummer", 11838}, -- Honor the Flame
        {"Midsummer", 11839}, -- Honor the Flame
        {"Midsummer", 11840}, -- Honor the Flame
        {"Midsummer", 11841}, -- Honor the Flame
        {"Midsummer", 11842}, -- Honor the Flame
        {"Midsummer", 11843}, -- Honor the Flame
        {"Midsummer", 11844}, -- Honor the Flame
        {"Midsummer", 11845}, -- Honor the Flame
        {"Midsummer", 11846}, -- Honor the Flame
        {"Midsummer", 11847}, -- Honor the Flame
        {"Midsummer", 11848}, -- Honor the Flame
        {"Midsummer", 11849}, -- Honor the Flame
        {"Midsummer", 11850}, -- Honor the Flame
        {"Midsummer", 11851}, -- Honor the Flame
        {"Midsummer", 11852}, -- Honor the Flame
        {"Midsummer", 11853}, -- Honor the Flame
        {"Midsummer", 11854}, -- Honor the Flame
        {"Midsummer", 11855}, -- Honor the Flame
        {"Midsummer", 11856}, -- Honor the Flame
        {"Midsummer", 11857}, -- Honor the Flame
        {"Midsummer", 11858}, -- Honor the Flame
        {"Midsummer", 11859}, -- Honor the Flame
        {"Midsummer", 11860}, -- Honor the Flame
        {"Midsummer", 11861}, -- Honor the Flame
        {"Midsummer", 11862}, -- Honor the Flame
        {"Midsummer", 11863}, -- Honor the Flame
        {"Midsummer", 11882}, -- Playing with Fire
        {"Midsummer", 11886}, -- Unusual Activity
        {"Midsummer", 11891}, -- An Innocent Disguise
        {"Midsummer", 11915}, -- Playing with Fire
        {"Midsummer", 11917}, -- Striking Back (level 22)
        {"Midsummer", 11921}, -- More Torch Tossing
        {"Midsummer", 11922}, -- Torch Tossing
        {"Midsummer", 11923}, -- Torch Catching
        {"Midsummer", 11924}, -- More Torch Catching
        {"Midsummer", 11925}, -- More Torch Catching
        {"Midsummer", 11926}, -- More Torch Tossing
        {"Midsummer", 11933}, -- Stealing the Exodar's Flame
        {"Midsummer", 11935}, -- Stealing Silvermoon's Flame
        {"Midsummer", 11947}, -- Striking Back (level 32)
        {"Midsummer", 11948}, -- Striking Back (level 43)
        {"Midsummer", 11952}, -- Striking Back (level 51)
        {"Midsummer", 11953}, -- Striking Back (level 60)
        {"Midsummer", 11954}, -- Striking Back (level 67)
        {"Midsummer", 11955}, -- Ahune, the Frost Lord
        {"Midsummer", 11964}, -- Incense for the Summer Scorchlings
        {"Midsummer", 11966}, -- Incense for the Festival Scorchlings
        {"Midsummer", 11970}, -- The Master of Summer Lore
        {"Midsummer", 11971}, -- The Spinner of Summer Tales
        {"Midsummer", 11972}, -- Shards of Ahune
        {"Midsummer", 12012}, -- Inform the Elder
        {"Midsummer", 13440}, -- Desecrate this Fire!
        {"Midsummer", 13441}, -- Desecrate this Fire!
        {"Midsummer", 13442}, -- Desecrate this Fire!
        {"Midsummer", 13443}, -- Desecrate this Fire!
        {"Midsummer", 13444}, -- Desecrate this Fire!
        {"Midsummer", 13445}, -- Desecrate this Fire!
        {"Midsummer", 13446}, -- Desecrate this Fire!
        {"Midsummer", 13447}, -- Desecrate this Fire!
        {"Midsummer", 13449}, -- Desecrate this Fire!
        {"Midsummer", 13450}, -- Desecrate this Fire!
        {"Midsummer", 13451}, -- Desecrate this Fire!
        {"Midsummer", 13453}, -- Desecrate this Fire!
        {"Midsummer", 13454}, -- Desecrate this Fire!
        {"Midsummer", 13455}, -- Desecrate this Fire!
        {"Midsummer", 13457}, -- Desecrate this Fire!
        {"Midsummer", 13458}, -- Desecrate this Fire!
        {"Midsummer", 13485}, -- Honor the Flame
        {"Midsummer", 13486}, -- Honor the Flame
        {"Midsummer", 13487}, -- Honor the Flame
        {"Midsummer", 13488}, -- Honor the Flame
        {"Midsummer", 13489}, -- Honor the Flame
        {"Midsummer", 13490}, -- Honor the Flame
        {"Midsummer", 13491}, -- Honor the Flame
        {"Midsummer", 13492}, -- Honor the Flame
        {"Midsummer", 13493}, -- Honor the Flame
        {"Midsummer", 13494}, -- Honor the Flame
        {"Midsummer", 13495}, -- Honor the Flame
        {"Midsummer", 13496}, -- Honor the Flame
        {"Midsummer", 13497}, -- Honor the Flame
        {"Midsummer", 13498}, -- Honor the Flame
        {"Midsummer", 13499}, -- Honor the Flame
        {"Midsummer", 13500}, -- Honor the Flame

        -- Noblegarden
        {"Noblegarden", 13479}, -- The Great Egg Hunt
        {"Noblegarden", 13480}, -- The Great Egg Hunt
        {"Noblegarden", 13483}, -- Spring Gatherers
        {"Noblegarden", 13484}, -- Spring Collectors
        {"Noblegarden", 13502}, -- A Tisket, a Tasket, a Noblegarden Basket
        {"Noblegarden", 13503}, -- A Tisket, a Tasket, a Noblegarden Basket

        -- Pilgrim's Bounty
        {"Pilgrim's Bounty", 14022}, -- Pilgrim's Bounty
        {"Pilgrim's Bounty", 14023}, -- Spice Bread Stuffing
        {"Pilgrim's Bounty", 14024}, -- Pumpkin Pie
        {"Pilgrim's Bounty", 14028}, -- Cranberry Chutney
        {"Pilgrim's Bounty", 14030}, -- They're Ravenous In Darnassus
        {"Pilgrim's Bounty", 14033}, -- Candied Sweet Potatoes
        {"Pilgrim's Bounty", 14035}, -- Slow-roasted Turkey
        {"Pilgrim's Bounty", 14036}, -- Pilgrim's Bounty
        {"Pilgrim's Bounty", 14037}, -- Spice Bread Stuffing
        {"Pilgrim's Bounty", 14040}, -- Pumpkin Pie
        {"Pilgrim's Bounty", 14041}, -- Cranberry Chutney
        {"Pilgrim's Bounty", 14043}, -- Candied Sweet Potatoes
        {"Pilgrim's Bounty", 14044}, -- Undersupplied in the Undercity
        {"Pilgrim's Bounty", 14047}, -- Slow-roasted Turkey
        {"Pilgrim's Bounty", 14048}, -- Can't Get Enough Turkey
        {"Pilgrim's Bounty", 14051}, -- Don't Forget The Stuffing!
        {"Pilgrim's Bounty", 14053}, -- We're Out of Cranberry Chutney Again?
        {"Pilgrim's Bounty", 14054}, -- Easy As Pie
        {"Pilgrim's Bounty", 14055}, -- She Says Potato
        {"Pilgrim's Bounty", 14058}, -- She Says Potato
        {"Pilgrim's Bounty", 14059}, -- We're Out of Cranberry Chutney Again?
        {"Pilgrim's Bounty", 14060}, -- Easy As Pie
        {"Pilgrim's Bounty", 14061}, -- Can't Get Enough Turkey
        {"Pilgrim's Bounty", 14062}, -- Don't Forget The Stuffing!
        {"Pilgrim's Bounty", 14064}, -- Sharing a Bountiful Feast
        {"Pilgrim's Bounty", 14065}, -- Sharing a Bountiful Feast

        -- Stranglethorn Fishing Extravaganza
        {"Stranglethorn Fishing Extravaganza", 8193}, -- Master Angler
        {"Stranglethorn Fishing Extravaganza", 8221}, -- Rare Fish - Keefer's Angelfish
        {"Stranglethorn Fishing Extravaganza", 8224}, -- Rare Fish - Dezian Queenfish
        {"Stranglethorn Fishing Extravaganza", 8225}, -- Rare Fish - Brownell's Blue Striped Racer
        {"Stranglethorn Fishing Extravaganza", 8228}, -- Could I get a Fishing Flier? (Alliance)
        {"Stranglethorn Fishing Extravaganza", 8229}, -- Could I get a Fishing Flier? (Horde)

        -- Winter Veil
        {"Winter Veil", 6961}, -- Great-father Winter is Here!
        {"Winter Veil", 6962}, -- Treats for Great-father Winter
        {"Winter Veil", 6963}, -- Stolen Winter Veil Treats
        {"Winter Veil", 6964}, -- The Reason for the Season
        {"Winter Veil", 6983}, -- You're a Mean One...
        {"Winter Veil", 6984}, -- A Smokywood Pastures' Thank You!
        {"Winter Veil", 7021}, -- Great-father Winter is Here!
        {"Winter Veil", 7022}, -- Greatfather Winter is Here!
        {"Winter Veil", 7023}, -- Greatfather Winter is Here!
        {"Winter Veil", 7024}, -- Great-father Winter is Here!
        {"Winter Veil", 7025}, -- Treats for Greatfather Winter
        {"Winter Veil", 7042}, -- Stolen Winter Veil Treats
        {"Winter Veil", 7043}, -- You're a Mean One...
        {"Winter Veil", 7045}, -- A Smokywood Pastures' Thank You!
        {"Winter Veil", 7061}, -- The Feast of Winter Veil
        {"Winter Veil", 7062}, -- The Reason for the Season
        {"Winter Veil", 7063}, -- The Feast of Winter Veil
        {"Winter Veil", 8744, nil, nil, WINTER_VEIL_GIFTS_EVENT_ID}, -- A Carefully Wrapped Present
        {"Winter Veil", 8746}, -- Metzen the Reindeer
        {"Winter Veil", 8762}, -- Metzen the Reindeer
        {"Winter Veil", 8763}, -- The Hero of the Day
        {"Winter Veil", 8768, nil, nil, WINTER_VEIL_GIFTS_EVENT_ID}, -- A Gaily Wrapped Present
        {"Winter Veil", 8769, nil, nil, WINTER_VEIL_GIFTS_EVENT_ID}, -- A Ticking Present
        {"Winter Veil", 8788, nil, nil, WINTER_VEIL_GIFTS_EVENT_ID}, -- A Gently Shaken Gift
        {"Winter Veil", 8799}, -- The Hero of the Day
        {"Winter Veil", 8803, nil, nil, WINTER_VEIL_GIFTS_EVENT_ID}, -- A Festive Gift
        {"Winter Veil", 8827}, -- Winter's Presents
        {"Winter Veil", 8828}, -- Winter's Presents
        {"Winter Veil", 8860, nil, nil, NEW_YEAR_EVENT_ID}, -- New Year Celebrations!
        {"Winter Veil", 8861, nil, nil, NEW_YEAR_EVENT_ID}, -- New Year Celebrations!
        {"Winter Veil", 13966, nil, nil, WINTER_VEIL_GIFTS_EVENT_ID}, -- A Winter Veil Gift
    }
end

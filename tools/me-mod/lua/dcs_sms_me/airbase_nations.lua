-- dcs_sms_me/airbase_nations.lua -- which nation each fixed airfield belongs to,
-- per DCS terrain. Used by the "Coalition by nation" Mass Edit form and the
-- airbase_nations / airbase_set_coalition_by_nation verbs.
--
-- Shape (built at load, see M.data):
--   M.data[<theatre id>][<airfield name>] = {
--       country     = '<exact DCS country name>',
--       disputed    = true|false,
--       note        = '<free text>' or nil,
--       unconfirmed = true when no web source pinned it down (location-based),
--       alias       = true when the name is an older / alternate spelling that
--                     the current ME list may not show (kept so old installs
--                     and renamed fields still match),
--   }
--   M.patterns[<theatre id>] = { { lua_pattern, country, note }, ... } for
--   families of helipads whose name says the nation (GermanyCW "H FRG 12").
--
-- Keys are the English airfield names from MOOSE develop AIRBASE.<map>
-- (runtime names; assumed equal to the ME display names, not yet checked in
-- a real ME). Lookups go through M.lookup(), which matches on a normalised
-- form (lowercase, letters and digits only) so "Dunkirk-Mardyck" and
-- "Dunkirk Mardyck" both hit.
--
-- Rules used:
--   * Present-day sovereign, or the de facto controller when disputed
--     (disputed = true, the other claimant named in the note).
--   * GermanyCW uses the 1980s split: FRG -> "Germany" (DCS has no West
--     Germany), GDR -> "GDR", West Berlin fields -> the Allied sector power.
--   * WWII maps (Normandy, TheChannel, MarianaIslandsWWII) use present-day
--     nations; the note gives the 1944 situation where it differs.
--   * Where DCS has no country for the real owner, the closest DCS country is
--     used and the note says so.
--   * Airfields not listed here are "unknown" and never touched by the
--     by-nation verb (e.g. Syria's numbered helipads HS02, HMed10, ...).
--
-- Sources (full per-terrain table with URLs in PM Folder\SMS\
-- airbase_nations_sources.md):
--   * Names: MOOSE develop Wrapper/Airbase.lua
--     https://raw.githubusercontent.com/FlightControl-Master/MOOSE/develop/Moose%20Development/Moose/Wrapper/Airbase.lua
--     plus each terrain's Mods/terrains/<map>/radio.lua (ICAO comments).
--   * Nations: Wikipedia "List of airports in <country>" pages and the
--     airport's own Wikipedia article; OurAirports for small Argentine and
--     Chilean strips; mil-airfields.de for Cold War German strips; ED forum /
--     newsletters for DCS-only names (Cullen, Gulechoba, T2/T3, Vuojarvi).

local M = {}

M.data = {}
M.patterns = {}

-- ME theatre ids (Mission.TheatreOfWarData.getName()) and the terrain folder
-- names some callers pass instead.
M.terrain_alias = {
    GermanyColdWar = 'GermanyCW',
    MarianasWWII   = 'MarianaIslandsWWII',
    Sinai          = 'SinaiMap',
    SouthAtlantic  = 'Falklands',
}

local function add(terrain, country, names, opts)
    opts = opts or {}
    local t = M.data[terrain]
    if not t then t = {}; M.data[terrain] = t end
    for _, n in ipairs(names) do
        t[n] = {
            country     = country,
            disputed    = opts.disputed and true or false,
            note        = opts.note,
            unconfirmed = opts.unconfirmed or nil,
            alias       = opts.alias or nil,
        }
    end
end

-- Per-name note override (keeps the add() lists short).
local function note(terrain, name, text)
    local e = M.data[terrain] and M.data[terrain][name]
    if e then e.note = text end
end

-- ===========================================================================
-- Caucasus
-- ===========================================================================
add('Caucasus', 'Russia', {
    'Anapa-Vityazevo', 'Beslan', 'Gelendzhik', 'Krasnodar-Center',
    'Krasnodar-Pashkovsky', 'Krymsk', 'Maykop-Khanskaya', 'Mineralnye Vody',
    'Mozdok', 'Nalchik', 'Novorossiysk', 'Sochi-Adler',
})
add('Caucasus', 'Georgia', {
    'Batumi', 'Kobuleti', 'Kutaisi', 'Senaki-Kolkhi', 'Soganlug',
    'Tbilisi-Lochini', 'Vaziani',
})
add('Caucasus', 'Abkhazia', { 'Gudauta', 'Sukhumi-Babushara' }, {
    disputed = true,
    note = 'De facto Abkhazia; Georgia claims (internationally recognised as Georgia)',
})

-- ===========================================================================
-- Nevada
-- ===========================================================================
add('Nevada', 'USA', {
    'Beatty', 'Boulder City', 'Creech', 'Echo Bay', 'Groom Lake',
    'Henderson Executive', 'Jean', 'Laughlin', 'Lincoln County',
    'McCarran International', 'Mesquite', 'Mina', 'Nellis', 'North Las Vegas',
    'Pahute Mesa', 'Tonopah', 'Tonopah Test Range',
})

-- ===========================================================================
-- Normandy (WWII map; present-day nations)
-- ===========================================================================
local CROWN = 'Crown Dependency, not part of the UK; UK used as closest DCS country. German-occupied 1940-45'
add('Normandy', 'UK', {
    'Bembridg', 'Biggin Hill', 'Chailey', 'Deanland', 'Detling', 'Eastchurch',
    'Farnborough', 'Ford', 'Friston', 'Funtington', 'Gravesend', 'Hawkinge',
    'Headcorn', 'Heathrow', 'High Halden', 'Holmsley South', 'Kenley',
    'Lashenden', 'Lymington', 'Lympne', 'Manston', 'Needs Oar Point',
    'Northolt', 'Odiham', 'Stoney Cross', 'Tangmere', 'West Malling',
})
add('Normandy', 'UK', { 'Alderney', 'Guernsey', 'Jersey' }, { note = CROWN })
add('Normandy', 'France', {
    'Abbeville Drucat', 'Amiens-Glisy', 'Argentan', 'Avranches Le Val-Saint-Pere',
    'Azeville', 'Barville', 'Bazenville', 'Beaumont-le-Roger', 'Beauvais-Tille',
    'Beny-sur-Mer', 'Bernay Saint Martin', 'Beuzeville', 'Biniville', 'Broglie',
    'Brucheville', 'Cardonville', 'Carpiquet', 'Chippelle', 'Conches',
    'Cormeilles-en-Vexin', 'Creil', 'Cretteville', 'Cricqueville-en-Bessin',
    'Deauville', 'Deux Jumeaux', 'Dinan-Trelivan', 'Dunkirk-Mardyck', 'Essay',
    'Evreux', 'Fecamp-Benouville', 'Flers', 'Goulet', 'Guyancourt', 'Hauterive',
    'Lantheuil', 'Le Molay', 'Lessay', 'Lignerolles', 'Longues-sur-Mer', 'Lonrai',
    'Maupertus', 'Meautis', 'Merville Calonne', 'Orly', 'Picauville', 'Poix',
    'Ronai', 'Rouen-Boos', 'Rucqueville', 'Saint Pierre du Mont',
    'Saint-Andre-de-lEure', 'Saint-Aubin', 'Saint-Omer Wizernes',
    'Saint-Pol-Bryas', 'Sainte-Croix-sur-Mer', 'Sainte-Laurent-sur-Mer',
    'Sommervieu', 'Triqueville', 'Villacoublay', 'Vrigny',
}, { note = 'German-occupied in 1944' })

-- ===========================================================================
-- TheChannel (WWII map; present-day nations)
-- ===========================================================================
add('TheChannel', 'UK', {
    'Biggin Hill', 'Detling', 'Eastchurch', 'Hawkinge', 'Headcorn',
    'High Halden', 'Lympne', 'Manston',
})
add('TheChannel', 'France', {
    'Abbeville Drucat', 'Dunkirk Mardyck', 'Merville Calonne',
    'Saint Omer Longuenesse',
}, { note = 'German-occupied 1940-44' })

-- ===========================================================================
-- Persian Gulf
-- ===========================================================================
add('PersianGulf', 'United Arab Emirates', {
    'Abu Dhabi Intl', 'Al Ain Intl', 'Al Dhafra AFB', 'Al Maktoum Intl',
    'Al Minhad AFB', 'Al-Bateen', 'Dubai Intl', 'Fujairah Intl', 'Liwa AFB',
    'Ras Al Khaimah Intl', 'Sas Al Nakheel', 'Sharjah Intl', 'Sir Abu Nuayr',
})
add('PersianGulf', 'United Arab Emirates', { 'Quasoura_airport' }, {
    unconfirmed = true,
    note = 'Taken as Qusahwira oil-field strip, Abu Dhabi (DCS-only name; not confirmed)',
})
add('PersianGulf', 'Oman', { 'Khasab' }, { note = 'Musandam exclave of Oman' })
add('PersianGulf', 'Iran', {
    'Bandar Abbas Intl', 'Bandar Lengeh', 'Bandar-e-Jask', 'Havadarya', 'Jiroft',
    'Kerman', 'Kish Intl', 'Lar', 'Lavan Island', 'Qeshm Island', 'Shiraz Intl',
    'Sirri Island',
})
add('PersianGulf', 'Iran', { 'Abu Musa Island', 'Tunb Island AFB', 'Tunb Kochak' }, {
    disputed = true,
    note = 'Held by Iran since 1971; the UAE claims',
})

-- ===========================================================================
-- Falklands / South Atlantic
-- ===========================================================================
add('Falklands', 'UK', {
    'Mount Pleasant', 'Port Stanley', 'Goose Green', 'San Carlos FOB', 'Gull Point',
}, {
    disputed = true,
    note = 'British Overseas Territory (Falkland Islands); Argentina claims',
})
add('Falklands', 'Chile', {
    'Almirante Schroeders', 'Franco Bianco', "O'Higgins", 'Pampa Guanaco',
    'Porvenir', 'Puerto Natales', 'Puerto Williams', 'Punta Arenas',
})
note('Falklands', 'Almirante Schroeders', 'SCDW, Dawson Island')
note('Falklands', 'Franco Bianco', 'SCSB, Cerro Sombrero')
note('Falklands', 'Pampa Guanaco', 'SCBI, Tierra del Fuego (Chile)')
add('Falklands', 'Argentina', {
    'Comandante Luis Piedrabuena', 'Cullen', 'El Calafate', 'Gobernador Gregores',
    'Puerto Santa Cruz', 'Rio Chico', 'Rio Gallegos', 'Rio Grande', 'Rio Turbio',
    'San Julian', 'Tolhuin', 'Ushuaia', 'Ushuaia Helo Port',
})
note('Falklands', 'Cullen', 'Oil-field strip, Tierra del Fuego (Argentina)')
-- 'Hipico Flying Club' left unknown: no source found.

-- ===========================================================================
-- Mariana Islands (modern) and Mariana Islands WWII
-- ===========================================================================
add('MarianaIslands', 'USA', {
    'Andersen AFB', 'Antonio B. Won Pat Intl', 'North West Field', 'Olf Orote',
    'Pagan Airstrip', 'Rota Intl', 'Saipan Intl', 'Tinian Intl',
}, { note = 'Guam / Northern Mariana Islands (US territories)' })
add('MarianaIslandsWWII', 'USA', {
    'Agana Airfield', 'Charon Kanoa Strip', 'Gurguan Point Airfield', 'Isley Field',
    'Kagman Point Airfield', 'Marpi Point Strip', 'Orote Airfield', 'Pagan Airstrip',
    'Rota Airfield', 'Ushi Point Airfield',
}, { note = 'Present-day US territory; Japanese-held until the 1944 US landings. Names from radio.lua ids, not checked in the ME' })
add('MarianaIslandsWWII', 'USA', { 'Airfield 3' }, { unconfirmed = true, note = 'radio.lua id Airfield_3; ME display name not confirmed' })

-- ===========================================================================
-- Syria (map covers Syria, Lebanon, Israel, Jordan, Cyprus, south Turkey, west Iraq)
-- ===========================================================================
add('Syria', 'Syria', {
    'Abu al-Duhur', 'Al-Dumayr', 'Al Qusayr', 'Aleppo', 'An Nasiriyah',
    'Bassel Al-Assad', 'Damascus', 'Deir ez-Zor', 'Hama', 'Jirah', 'Khalkhalah',
    'Kharab Ishk', 'Kuweires', 'Marj Ruhayyil', 'Marj as Sultan North',
    'Marj as Sultan South', 'Mezzeh', 'Minakh', 'Palmyra', 'Qabr as Sitt',
    'Sayqal', 'Shayrat', 'T2', 'T3', 'Tabqa', 'Taftanaz', 'Tal Siman',
    "Tha'lah", 'Tiyas',
})
add('Syria', 'Syria', { 'At Tanf' }, { note = 'Syrian territory; US-led coalition garrison' })
note('Syria', 'T2', 'Abandoned strip at IPC pumping station T-2, Deir ez-Zor desert')
note('Syria', 'T3', 'Abandoned strip at IPC pumping station T-3 (Pump Station 3)')
note('Syria', 'Kharab Ishk', 'Near Kobani; SDF / US-held during the civil war')
note('Syria', 'Tal Siman', 'Raqqa governorate')
add('Syria', 'Turkey', {
    'Adana Sakirpasa', 'Adiyaman', 'Chukurova', 'Diyarbakir', 'Gaziantep',
    'Gazipasa', 'Gulechoba', 'Hatay', 'Incirlik', 'Kahramanmaras', 'Konya',
    'Sanliurfa', 'Sanliurfa Heliport',
})
note('Syria', 'Gulechoba', 'Military strip NW of Diyarbakir (DCS 2026 map expansion)')
add('Syria', 'Turkey', { 'Ercan', 'Gecitkale', 'Pinarbashi' }, {
    disputed = true,
    note = 'Northern Cyprus (recognised only by Turkey); Turkey used as closest DCS country; Cyprus claims',
})
add('Syria', 'Cyprus', { 'Lakatamia', 'Larnaca', 'Paphos' })
add('Syria', 'UN', { 'Nicosia' }, {
    disputed = true,
    note = 'Old Nicosia airport, inside the UN buffer zone (UNFICYP); Cyprus is sovereign',
})
add('Syria', 'UK', { 'Akrotiri', 'Kingsfield' }, {
    note = 'UK Sovereign Base Area on Cyprus (Kingsfield = Dhekelia)',
})
add('Syria', 'Lebanon', {
    'Beirut-Rafic Hariri', 'Rayak', 'Rene Mouawad', 'Wujah Al Hajar',
})
add('Syria', 'Lebanon', { 'Naqoura' }, { note = 'UNIFIL headquarters, south Lebanon' })
add('Syria', 'Israel', {
    'Ben Gurion', 'Eyn Shemer', 'Haifa', 'Hatzerim', 'Hatzor', 'Herzliya',
    'Kiryat Shmona', 'Megiddo', 'Nevatim', 'Palmachim', 'Ramat David',
    'Rosh Pina', 'Tel Nof', 'Teyman',
})
add('Syria', 'Israel', { 'Kedem' }, { unconfirmed = true, note = 'DCS-only name; placed in Israel, not confirmed' })
add('Syria', 'Jordan', {
    'H4', 'H4 Emergency', 'King Abdullah II', 'King Hussein Air College', 'Marka',
    'Muwaffaq Salti', 'Prince Hassan', 'Ruwayshid', 'Zarqa',
})
add('Syria', 'Jordan', { 'Amman' }, { alias = true, note = 'Old DCS name of Marka' })
add('Syria', 'Iraq', { 'H3', 'H3 Northwest', 'H3 Southwest' }, { note = 'Anbar, western Iraq' })

-- ===========================================================================
-- Sinai
-- ===========================================================================
add('SinaiMap', 'Egypt', {
    'Abu Rudeis', 'Abu Suwayr', 'Al Bahr al Ahmar', 'Al Ismailiyah',
    'Al Khatatbah', 'Al Mansurah', 'Al Rahmaniyah Air Base', 'As Salihiyah',
    'AzZaqaziq', 'Baluza', 'Beni Suef', 'Bilbeis Air Base', 'Bir Hasanah',
    'Birma Air Base', 'Borg El Arab International Airport',
    'Cairo International Airport', 'Cairo West', 'Difarsuwar Airfield',
    'El Arish', 'El Gora', 'El Minya', 'Fayed', 'Gebel El Basur Air Base',
    'Hurghada International Airport', 'Inshas Airbase', 'Jiyanklis Air Base',
    'Kibrit Air Base', 'Kom Awshim', 'Melez', 'Quwaysina',
    'Sharm El Sheikh International Airport', 'St Catherine',
    'Taba International Airport', 'Wadi Abu Rish', 'Wadi al Jandali',
})
add('SinaiMap', 'Egypt', { 'Abu Sultan' }, { alias = true, note = 'In radio.lua; not in the MOOSE list' })
add('SinaiMap', 'Israel', {
    'Ben-Gurion', 'Ein Shamer', 'Hatzerim', 'Hatzor', 'Megiddo', 'Nevatim', 'Ovda',
    'Palmachim', 'Ramon Airbase', 'Ramon International Airport',
    'Tel Nof',
})
add('SinaiMap', 'Israel', { 'Ramat David' }, { unconfirmed = true, note = 'radio.lua id RamatDavidAirbase; MOOSE lists it on Syria only, ME name on Sinai not confirmed' })
add('SinaiMap', 'Israel', { 'Sde Dov' }, { note = 'Tel Aviv; closed 2019' })
add('SinaiMap', 'Israel', { 'Kedem' }, { unconfirmed = true, note = 'DCS-only name; placed in Israel, not confirmed' })
add('SinaiMap', 'Saudi Arabia', { 'King Feisal Air Base', 'Tabuk', 'TabukHeliBase' })
add('SinaiMap', 'Syria', { 'Damascus Intl', 'Khalkhalah Air Base', 'Mezzeh Air Base' })
add('SinaiMap', 'Lebanon', { 'Rafic Hariri Intl' })

-- ===========================================================================
-- Kola
-- ===========================================================================
add('Kola', 'Russia', {
    'Afrikanda', 'Alakurtti', 'Kalevala', 'Kilpyavr', 'Koshka Yavr',
    'Luostari Pechenga', 'Monchegorsk', 'Murmansk International', 'Olenya',
    'Poduzhemye', 'Severomorsk-1', 'Severomorsk-3',
})
add('Kola', 'Norway', {
    'Alta', 'Andoya', 'Banak', 'Bardufoss', 'Bodo', 'Evenes', 'Kirkenes',
})
add('Kola', 'Norway', { 'Lakselv', 'Tromso' }, { alias = true, note = 'radio.lua name (Lakselv = Banak)' })
add('Kola', 'Sweden', {
    'Arvidsjaur', 'Boden Heli Base', 'Hemavan', 'Jokkmokk', 'Kalixfors',
    'Kallax', 'Kiruna', 'Vidsel',
})
add('Kola', 'Sweden', { 'Vuojarvi' }, {
    unconfirmed = true,
    note = 'Road strip, formerly "BAS100" in DCS (Swedish Bas road-base naming); country not confirmed',
})
add('Kola', 'Sweden', { 'BAS100' }, { alias = true, unconfirmed = true, note = 'Old DCS name of Vuojarvi' })
add('Kola', 'Finland', {
    'Enontekio', 'Hosio', 'Ivalo', 'Kemi Tornio', 'Kittila', 'Kuusamo',
    'Rovaniemi', 'Sodankyla',
})

-- ===========================================================================
-- Iraq
-- ===========================================================================
add('Iraq', 'Iraq', {
    'Al-Asad Airbase', 'Al-Kut Airport', 'Al-Sahra Airport', 'Al-Salam Airbase',
    'Al-Taji Airport', 'Al-Taquddum Airport', 'Baghdad International Airport',
    'Balad Airbase', 'H-2 Airbase', 'H-3 Main Airbase', 'H-3 Northwest Airbase',
    'H-3 Southwest Airbase', 'K1 Base', 'Kirkuk International Airport',
    'Mosul International Airport', 'Qayyarah Airfield West',
})
add('Iraq', 'Iraq', {
    'Bashur Airport', 'Erbil International Airport',
    'Sulaimaniyah International Airport',
}, { note = 'Kurdistan Region (KRG), part of Iraq' })
add('Iraq', 'Iran', { 'Kharg' }, { alias = true, note = 'Kharg Island (OIBQ), in radio.lua only' })

-- ===========================================================================
-- Afghanistan
-- ===========================================================================
add('Afghanistan', 'Afghanistan', {
    'Bagram', 'Bamyan', 'Bost', 'Camp Bastion', 'Camp Bastion Heliport',
    'Chaghcharan', 'Dwyer', 'FOB Camp Dubs', 'FOB Clark', 'FOB Salerno',
    'FOB Thunder', 'Farah', 'Gardez', 'Ghazni Heliport', 'Herat', 'Jalalabad',
    'Kabul', 'Kandahar', 'Kandahar Heliport', 'Khost', 'Maymana Zahiraddin Faryabi',
    'Nimroz', 'Qala i Naw', 'Sharana', 'Shindand', 'Shindand Heliport', 'Tarinkot',
    'Urgoon Heliport',
})
add('Afghanistan', 'Afghanistan', { 'Khost Heliport', 'Zaranj' }, { alias = true, note = 'Older / radio.lua name' })

-- ===========================================================================
-- Cold War Germany (1980s era)
-- ===========================================================================
local FRG = 'West Germany (FRG); DCS has no FRG country, "Germany" used'
add('GermanyCW', 'Germany', {
    'Adelsheim', 'Airracing Frankfurt', 'Airracing Koblenz', 'Airracing Lubeck',
    'Bad Durkheim', 'Bitburg', 'Braunschweig', 'Bremen', 'Buchel', 'Buckeburg',
    'Celle', 'Cologne', 'Dusseldorf', 'Fassberg', 'Frankfurt', 'Fritzlar', 'Fulda',
    'Gelnhausen', 'Giebelstadt', 'Glindbruchkippe', 'Gutersloh', 'Hahn',
    'Hamburg', 'Hamburg Finkenwerder', 'Hannover', 'Heidelberg', 'Herrenteich',
    'Hildesheim', 'Hockenheim', 'Kiel', 'Landstuhl', 'Langenselbold', 'Lubeck',
    'Luneburg', 'Mainz Finthen', 'Mendig', 'Nordholz', 'Northeim', 'Norvenich',
    'Ober-Morlen', 'Pferdsfeld', 'Pottschutthohe', 'Ramstein', 'Rinteln',
    'Schweinfurt', 'Sembach', 'Sittensen', 'Spangdahlem', 'Uelzen', 'Uetersen',
    'Ummern', 'Verden-Scharnhorst', 'Walldorf', 'Weser Wumme', 'Wiesbaden',
    'Worms', 'Wunstorf', 'Zweibrucken',
}, { note = FRG })
note('GermanyCW', 'Glindbruchkippe', FRG .. '; Peine-Glindbruchkippe, Lower Saxony')
note('GermanyCW', 'Pottschutthohe', FRG .. '; Pirmasens airfield sits on the Pottschuetthoehe')
add('GermanyCW', 'GDR', {
    'Allstedt', 'Altes Lager', 'Barth', 'Bienenfarm', 'Bindersleben', 'Brand',
    'Brandis', 'Briest', 'Cochstedt', 'Damgarten', 'Dedelow', 'Dessau',
    'Falkenberg', 'Finow', 'Gardelegen', 'Garz', 'Gross Mohrdorf', 'Grosse Wiese',
    'Haina', 'Hasselfelde', 'Holzdorf', 'Kammermark', 'Kothen', 'Laage', 'Larz',
    'Leipzig Mockau', 'Mahlwinkel', 'Marxwalde', 'Merseburg', 'Neubrandenburg',
    'Neuruppin', 'Obermehler Schlotheim', 'Oranienburg', 'Parchim', 'Peenemunde',
    'Perwenitz', 'Pinnow', 'Schkeuditz', 'Schonefeld', 'Sperenberg', 'Stendal',
    'Templin', 'Tutow', 'Waren Vielist', 'Werneuchen', 'Wismar', 'Wittstock',
    'Zerbst', 'Zollschen',
}, { note = 'East Germany (GDR); many were Soviet (GSFG) bases' })
note('GermanyCW', 'Haina', 'GDR; Soviet auxiliary strip near Eisenach-Kindel')
note('GermanyCW', 'Grosse Wiese', 'GDR; Ballenstedt, Saxony-Anhalt')
add('GermanyCW', 'GDR', { 'Thurland' }, {
    unconfirmed = true,
    note = 'Placed by the village name (Thurland, Saxony-Anhalt, GDR side); strip not found in sources',
})
add('GermanyCW', 'GDR', { 'Leipzig Halle' }, { alias = true, note = 'Old DCS name of Schkeuditz' })
add('GermanyCW', 'USA', { 'Tempelhof' }, { note = 'West Berlin, American sector (FRG-aligned); USAF base' })
add('GermanyCW', 'France', { 'Tegel' }, { note = 'West Berlin, French sector (FRG-aligned)' })
add('GermanyCW', 'UK', { 'Gatow' }, { note = 'West Berlin, British sector (FRG-aligned); RAF Gatow' })
add('GermanyCW', 'Poland', { 'Chojna', 'Szczecin-Goleniow' })
note('GermanyCW', 'Chojna', 'Poland; Soviet Northern Group of Forces base in the Cold War')
add('GermanyCW', 'Denmark', { 'Bornholm', 'Kastrup' })
add('GermanyCW', 'Sweden', { 'Revinge', 'Sturup' })
-- 'Tagra' left unknown: no source found.

M.patterns.GermanyCW = {
    { '^H Radar FRG', 'Germany', FRG .. '; radar-site helipad' },
    { '^H Radar GDR', 'GDR',     'GDR radar-site helipad' },
    { '^H Med FRG',   'Germany', FRG .. '; medical helipad' },
    { '^H Med GDR',   'GDR',     'GDR medical helipad' },
    { '^H FRG',       'Germany', FRG .. '; helipad' },
    { '^H GDR',       'GDR',     'GDR helipad' },
}

-- ===========================================================================
-- Lookup helpers
-- ===========================================================================

function M.normalize(name)
    if type(name) ~= 'string' then return nil end
    return (name:lower():gsub('[^%w]', ''))
end

function M.canonical_terrain(terrain)
    if type(terrain) ~= 'string' then return nil end
    return M.terrain_alias[terrain] or terrain
end

local norm_index = {}   -- terrain -> normalised name -> data key

local function index_for(terrain)
    local idx = norm_index[terrain]
    if idx then return idx end
    idx = {}
    for name in pairs(M.data[terrain] or {}) do
        idx[M.normalize(name)] = name
    end
    norm_index[terrain] = idx
    return idx
end

-- lookup(terrain, airfield_name) -> entry (with .key = data name) or nil.
-- Exact key first, then the normalised match, then the helipad patterns.
function M.lookup(terrain, name)
    terrain = M.canonical_terrain(terrain)
    if not terrain or type(name) ~= 'string' then return nil end
    local t = M.data[terrain]
    if t then
        local e = t[name]
        local key = name
        if not e then
            key = index_for(terrain)[M.normalize(name)]
            e = key and t[key]
        end
        if e then
            return {
                key = key, country = e.country, disputed = e.disputed,
                note = e.note, unconfirmed = e.unconfirmed, alias = e.alias,
            }
        end
    end
    for _, p in ipairs(M.patterns[terrain] or {}) do
        if name:find(p[1]) then
            return { key = name, country = p[2], disputed = false, note = p[3], pattern = true }
        end
    end
    return nil
end

function M.terrains()
    local out = {}
    for k in pairs(M.data) do out[#out + 1] = k end
    table.sort(out)
    return out
end

return M

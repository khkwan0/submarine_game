-- Lists of submarine names by nationality for unique sonar signature identification
local M = {}

M.Russia = {
    "Severodvinsk", "Kazan", "Novosibirsk", "Krasnoyarsk", "Arkhangelsk",
    "Perm", "Ulyanovsk", "Voronezh", "Vladivostok", "Belgorod",
    "Khabarovsk", "Kursk", "Orel", "Smolensk", "Tomsk",
    "Omsk", "Tver", "Kuzbass", "Magadan", "Samara",
    "Bratsk", "Pskov", "Obninsk", "Tambov", "Volgograd",
    "Murmansk", "Petropavlovsk", "Kamchatka", "Sakhalin", "Baikal",
    "Ural", "Sibir", "Yenisei", "Volga", "Neva",
    "Don", "Amur", "Ob", "Irtysh", "Kama",
    "Dvina", "Angara", "Lena", "Pechora", "Onega",
    "Ladoga", "Elbrus", "Kazbek", "Taiga", "Tundra",
    "Buran", "Shtorm", "Taifun", "Vikhr", "Grom",
    "Molniya", "Smerch", "Borei", "Knyaz Vladimir", "Knyaz Oleg",
    "Generalissimus Suvorov", "Imperator Aleksandr III", "Knyaz Pozharsky", "Dmitry Donskoy", "Aleksandr Nevsky",
    "Vladimir Monomakh", "Yuri Dolgoruky", "Akula", "Bars", "Leopard",
    "Tigr", "Volk", "Kuguar", "Gepard", "Vepr",
    "Pantera", "Rys", "Sokol", "Berkut", "Korshun",
    "Yastreb", "Krechet", "Burevestnik", "Albatros", "Kronshtadt",
    "Lada", "Velikiye Luki", "Sankt-Peterburg", "Varshavyanka", "Novorossiysk",
    "Rostov-na-Donu", "Stary Oskol", "Krasnodar", "Veliky Novgorod", "Kolpino",
    "Magadansky", "Vologda", "Kaluga", "Yaroslavl", "Saratov",
}

M.USA = {
    "Virginia", "Texas", "Hawaii", "North Carolina", "New Hampshire",
    "New Mexico", "Missouri", "California", "Mississippi", "Minnesota",
    "North Dakota", "John Warner", "Illinois", "Washington", "Colorado",
    "Indiana", "South Dakota", "Delaware", "Vermont", "Oregon",
    "Montana", "Hyman G. Rickover", "New Jersey", "Iowa", "Massachusetts",
    "Idaho", "Arkansas", "Utah", "Oklahoma", "Arizona",
    "Barb", "Tang", "Wahoo", "Growler", "Harder",
    "Flasher", "Rasher", "Spadefish", "Silversides", "Trigger",
    "Gato", "Balao", "Tench", "Nautilus", "Seawolf",
    "Connecticut", "Jimmy Carter", "Los Angeles", "Baton Rouge", "Philadelphia",
    "Memphis", "Omaha", "Cincinnati", "Groton", "Birmingham",
    "New York City", "Indianapolis", "Bremerton", "Jacksonville", "Dallas",
    "La Jolla", "Phoenix", "Boston", "Baltimore", "City of Corpus Christi",
    "Albuquerque", "Portsmouth", "Minneapolis-Saint Paul", "Hyman Rickover", "Olympia",
    "Honolulu", "Providence", "Pittsburgh", "Chicago", "Key West",
    "Louisville", "Helena", "Newport News", "San Juan", "Pasadena",
    "Albany", "Topeka", "Miami", "Scranton", "Alexandria",
    "Asheville", "Jefferson City", "Annapolis", "Springfield", "Columbus",
    "Santa Fe", "Boise", "Montpelier", "Charlotte", "Hampton",
    "Toledo", "Tucson", "Columbia", "Greeneville", "Cheyenne",
}

-- Pick a name for the given nationality, avoiding already-used names when possible
function M.pick_name(nationality, used_names)
    local list = M[nationality or "Russia"] or M.Russia
    if not used_names then
        return list[math.random(1, #list)]
    end
    local candidates = {}
    for _, name in ipairs(list) do
        if not used_names[name] then
            candidates[#candidates + 1] = name
        end
    end
    if #candidates == 0 then
        return list[math.random(1, #list)]
    end
    return candidates[math.random(1, #candidates)]
end

return M

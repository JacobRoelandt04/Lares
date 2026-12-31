.pragma library

// =============================================================================
// GenreIcons.js
//
// Maps real-world music genres to Material Design Nerd Font glyphs (md-*,
// U+F0001..U+F1FFF — unified stroke weight with the player's transport and bar
// icons) and cohesive musical families (which PlayerLibrary maps to Theme
// tokens).
//
// Every codepoint below is verified against assets/fonts/SymbolsNerdFont-Regular.ttf.
// Lookup normalizes case, diacritics, punctuation, and whitespace so spelling
// variants ("Synth-Pop", "Synth Pop", "synthpop", "Kankyō Ongaku", "R&B") hit
// the same entry, with a keyword/root fallback for unseen or compound subgenres
// before defaulting to md-music_note.
// =============================================================================

// Verified Material Design Nerd Font codepoints (SymbolsNerdFont-Regular.ttf)
const I = {
    // Instruments & music notation
    guitarElectric: 0xF02C4, // md-guitar_electric
    guitarAcoustic: 0xF0771, // md-guitar_acoustic
    guitarPick:     0xF02C5, // md-guitar_pick
    piano:          0xF067D, // md-piano
    violin:         0xF060F, // md-violin
    saxophone:      0xF0609, // md-saxophone
    trumpet:        0xF1096, // md-trumpet
    bugle:          0xF0DB4, // md-bugle
    clefTreble:     0xF0F70, // md-music_clef_treble
    clefBass:       0xF0F6F, // md-music_clef_bass
    musicNote:      0xF0387, // md-music_note
    musicSixteenth: 0xF038C, // md-music_note_sixteenth
    musicCircle:    0xF0386, // md-music_circle
    musicBox:       0xF0384, // md-music_box
    metronome:      0xF07DA, // md-metronome

    // Playback hardware & audio gear
    album:          0xF0025, // md-album
    disc:           0xF05EE, // md-disc
    recordPlayer:   0xF099A, // md-record_player
    cassette:       0xF09D4, // md-cassette
    boombox:        0xF05DC, // md-boombox
    amplifier:      0xF0030, // md-amplifier
    speaker:        0xF04C3, // md-speaker
    speakerMulti:   0xF0D38, // md-speaker_multiple
    headphones:     0xF02CB, // md-headphones
    microphone:     0xF036C, // md-microphone
    micVariant:     0xF0370, // md-microphone_variant
    radio:          0xF0439, // md-radio
    radioTower:     0xF043B, // md-radio_tower
    podcast:        0xF0994, // md-podcast
    broadcast:      0xF1720, // md-broadcast

    // Waveforms & electronics
    sineWave:       0xF095B, // md-sine_wave
    sawtoothWave:   0xF147A, // md-sawtooth_wave
    squareWave:     0xF147B, // md-square_wave
    triangleWave:   0xF147C, // md-triangle_wave
    waveform:       0xF147D, // md-waveform
    equalizer:      0xF0EA2, // md-equalizer
    pulse:          0xF0430, // md-pulse
    tune:           0xF062E, // md-tune
    tuneVertical:   0xF066A, // md-tune_vertical
    chip:           0xF061A, // md-chip
    memory:         0xF035B, // md-memory
    robot:          0xF06A9, // md-robot
    factory:        0xF020F, // md-factory
    cogs:           0xF08D6, // md-cogs

    // Stage, screen & games
    filmstrip:      0xF0230, // md-filmstrip
    movieOpen:      0xF0FCE, // md-movie_open
    tvClassic:      0xF07F4, // md-television_classic
    dramaMasks:     0xF0D02, // md-drama_masks
    gamepad:        0xF0297, // md-gamepad_variant
    spaceInvaders:  0xF0BC9, // md-space_invaders
    gameBoy:        0xF1393, // md-nintendo_game_boy

    // Intensity, metal, dark & gothic
    skull:          0xF068C, // md-skull
    skullCross:     0xF0BC6, // md-skull_crossbones
    bat:            0xF0B5F, // md-bat
    ghost:          0xF02A0, // md-ghost
    coffin:         0xF0B7F, // md-coffin
    spider:         0xF11EA, // md-spider
    castle:         0xF011A, // md-castle
    crown:          0xF01A5, // md-crown
    sword:          0xF04E5, // md-sword
    swordCross:     0xF0787, // md-sword_cross
    shield:         0xF0498, // md-shield
    axe:            0xF08C8, // md-axe
    anvil:          0xF089B, // md-anvil
    hammer:         0xF08EA, // md-hammer
    fire:           0xF0238, // md-fire
    volcano:        0xF1A83, // md-volcano
    lightning:      0xF140B, // md-lightning_bolt
    flash:          0xF0241, // md-flash
    biohazard:      0xF00A7, // md-biohazard
    radioactive:    0xF043C, // md-radioactive
    devil:          0xF0C6F, // md-emoticon_devil

    // Atmosphere, sky & weather
    cloud:          0xF015F, // md-cloud
    fog:            0xF0591, // md-weather_fog
    night:          0xF0594, // md-weather_night
    sunset:         0xF059A, // md-weather_sunset
    pouring:        0xF0596, // md-weather_pouring
    windy:          0xF059D, // md-weather_windy
    weatherBolt:    0xF0593, // md-weather_lightning
    sunny:          0xF0599, // md-weather_sunny
    snowflake:      0xF0717, // md-snowflake
    moonWaning:     0xF0F65, // md-moon_waning_crescent
    moonFull:       0xF0F62, // md-moon_full
    starShooting:   0xF1741, // md-star_shooting
    starFour:       0xF0AE2, // md-star_four_points
    shimmer:        0xF1545, // md-shimmer
    flare:          0xF0D72, // md-flare
    blurRadial:     0xF00B8, // md-blur_radial
    blur:           0xF00B5, // md-blur

    // Nature, geography & travel
    palmTree:       0xF1055, // md-palm_tree
    pineTree:       0xF0405, // md-pine_tree
    forest:         0xF1897, // md-forest
    cactus:         0xF0DB5, // md-cactus
    campfire:       0xF0EDD, // md-campfire
    leaf:           0xF032A, // md-leaf
    leafMaple:      0xF0C93, // md-leaf_maple
    spa:            0xF0CD1, // md-spa
    flower:         0xF024A, // md-flower
    tulip:          0xF09F1, // md-flower_tulip
    poppy:          0xF0D08, // md-flower_poppy
    clover:         0xF0816, // md-clover
    mushroom:       0xF07DF, // md-mushroom
    waves:          0xF078D, // md-waves
    water:          0xF058C, // md-water
    surfing:        0xF1746, // md-surfing
    beach:          0xF0092, // md-beach
    island:         0xF104F, // md-island
    sailBoat:       0xF0EC8, // md-sail_boat
    anchor:         0xF0031, // md-anchor
    mountains:      0xF02F5, // md-image_filter_hdr
    butterfly:      0xF1589, // md-butterfly
    owl:            0xF03D2, // md-owl
    bird:           0xF15C6, // md-bird

    // Urban, road, cosmos & science
    city:           0xF0146, // md-city
    cityVariant:    0xF0A36, // md-city_variant
    bridge:         0xF0618, // md-bridge
    highway:        0xF05F7, // md-highway
    road:           0xF0462, // md-road_variant
    carSports:      0xF07AC, // md-car_sports
    train:          0xF052C, // md-train
    rocket:         0xF14DE, // md-rocket_launch
    orbit:          0xF0018, // md-orbit
    atom:           0xF0768, // md-atom
    alien:          0xF089A, // md-alien
    ufo:            0xF10C4, // md-ufo
    telescope:      0xF0B4E, // md-telescope
    spaceStation:   0xF1383, // md-space_station
    brain:          0xF09D1, // md-brain
    flask:          0xF0093, // md-flask
    eye:            0xF0208, // md-eye
    crystalBall:    0xF0B2F, // md-crystal_ball
    magicStaff:     0xF1844, // md-magic_staff
    autoFix:        0xF0068, // md-auto_fix
    infinity:       0xF06E4, // md-infinity
    hexagonMulti:   0xF06E1, // md-hexagon_multiple
    compass:        0xF018B, // md-compass
    compassRose:    0xF1382, // md-compass_rose
    earth:          0xF01E7, // md-earth

    // Culture, lifestyle & mood
    palette:        0xF03D8, // md-palette
    brush:          0xF00E3, // md-brush
    feather:        0xF06D3, // md-feather
    pillar:         0xF0702, // md-pillar
    book:           0xF05DA, // md-book_open_page_variant
    coffee:         0xF0176, // md-coffee
    tea:            0xF0D9E, // md-tea
    bed:            0xF02E3, // md-bed
    sofa:           0xF04B9, // md-sofa
    candle:         0xF05E2, // md-candle
    lamp:           0xF06B5, // md-lamp
    meditation:     0xF117B, // md-meditation
    yinYang:        0xF0680, // md-yin_yang
    church:         0xF0144, // md-church
    mosque:         0xF1827, // md-mosque
    bell:           0xF009A, // md-bell
    cocktail:       0xF0356, // md-glass_cocktail
    wine:           0xF0876, // md-glass_wine
    mug:            0xF1116, // md-glass_mug_variant
    sunglasses:     0xF04E0, // md-sunglasses
    sneaker:        0xF15C8, // md-shoe_sneaker
    fedora:         0xF0BA4, // md-hat_fedora
    horseshoe:      0xF0A58, // md-horseshoe
    ballroom:       0xF15FB, // md-dance_ballroom
    partyPopper:    0xF1056, // md-party_popper
    heart:          0xF02D1, // md-heart
    heartBroken:    0xF02D4, // md-heart_broken
    diamond:        0xF01C8, // md-diamond_stone
    chili:          0xF07B2, // md-chili_hot
    umbrella:       0xF054A, // md-umbrella
    happy:          0xF0C71, // md-emoticon_happy
    cool:           0xF0C6B  // md-emoticon_cool
};

// Diacritic folding table (engine-independent — does not assume ICU NFD)
const FOLD_MAP = {
    "á": "a", "à": "a", "â": "a", "ä": "a", "ã": "a", "å": "a", "ā": "a", "ă": "a", "ą": "a",
    "é": "e", "è": "e", "ê": "e", "ë": "e", "ē": "e", "ĕ": "e", "ė": "e", "ę": "e", "ě": "e",
    "í": "i", "ì": "i", "î": "i", "ï": "i", "ĩ": "i", "ī": "i", "ĭ": "i", "į": "i",
    "ó": "o", "ò": "o", "ô": "o", "ö": "o", "õ": "o", "ø": "o", "ō": "o", "ŏ": "o", "ő": "o",
    "ú": "u", "ù": "u", "û": "u", "ü": "u", "ũ": "u", "ū": "u", "ŭ": "u", "ů": "u", "ű": "u",
    "ý": "y", "ÿ": "y", "ñ": "n", "ń": "n", "ç": "c", "ć": "c", "č": "c",
    "ś": "s", "š": "s", "ź": "z", "ż": "z", "ž": "z", "ř": "r", "ł": "l", "ď": "d", "ť": "t",
    "ß": "ss", "æ": "ae", "œ": "oe"
};

function _foldDiacritics(s) {
    let out = "";
    for (let i = 0; i < s.length; i++) {
        const ch = s.charAt(i);
        out += FOLD_MAP[ch] !== undefined ? FOLD_MAP[ch] : ch;
    }
    return out;
}

// Take the primary genre when given a multi-genre display string ("Rock, Shoegaze")
function _firstGenre(raw) {
    const s = String(raw || "").trim();
    if (s === "") return "";
    // Split on comma or semicolon (preserve slashes like "R&B/Soul" only if no comma)
    const cut = s.search(/[,;]/);
    return cut >= 0 ? s.substring(0, cut).trim() : s;
}

// Normalized spaced string for keyword matching
function _normWords(raw) {
    let s = _foldDiacritics(_firstGenre(raw).toLowerCase());
    s = s.replace(/\br\s*&\s*b\b/g, "rnb")
         .replace(/\bd\s*&\s*b\b/g, "dnb")
         .replace(/\bdrum\s*(?:&|\+|'n'|n)\s*bass\b/g, "drum and bass")
         .replace(/\brock\s*(?:&|\+|'n'|n)\s*roll\b/g, "rock and roll")
         .replace(/[&+/]/g, " ")
         .replace(/['’`]/g, "")
         .replace(/[^a-z0-9]+/g, " ")
         .trim();
    return s;
}

// Compact alphanumeric key ("Synth-Pop" == "Synth Pop" == "synthpop")
function _compact(words) {
    return words.replace(/\s+/g, "");
}

// Exact genre lookup: compactKey -> [codepoint, family]
// Families: "rock" | "metal" | "electronic" | "ambient" | "shoegaze" |
//           "dreampop" | "soundtrack" | "jazz" | "classical" | "hiphop" |
//           "folk" | "experimental"
const EXACT = {
    // ---- Rock & Indie ----
    "rock":               [I.guitarElectric, "rock"],
    "alternativerock":    [I.guitarPick,     "rock"],
    "altrock":            [I.guitarPick,     "rock"],
    "alternative":        [I.guitarPick,     "rock"],
    "indierock":          [I.amplifier,      "rock"],
    "indie":              [I.amplifier,      "rock"],
    "classicrock":        [I.recordPlayer,   "rock"],
    "hardrock":           [I.flash,          "rock"],
    "softrock":           [I.feather,        "rock"],
    "heartlandrock":      [I.highway,        "rock"],
    "southernrock":       [I.road,           "rock"],
    "bluesrock":          [I.guitarElectric, "rock"],
    "folkrock":           [I.guitarAcoustic, "rock"],
    "countryrock":        [I.horseshoe,      "rock"],
    "garagerock":         [I.amplifier,      "rock"],
    "surfrock":           [I.surfing,        "rock"],
    "surf":               [I.surfing,        "rock"],
    "yachtrock":          [I.sailBoat,       "rock"],
    "stonerrock":         [I.volcano,        "rock"],
    "desertrock":         [I.cactus,         "rock"],
    "spacerock":          [I.rocket,         "rock"],
    "krautrock":          [I.train,          "rock"],
    "postrock":           [I.mountains,      "rock"],
    "mathrock":           [I.hexagonMulti,   "rock"],
    "progressiverock":    [I.hexagonMulti,   "rock"],
    "progrock":           [I.hexagonMulti,   "rock"],
    "prog":               [I.hexagonMulti,   "rock"],
    "artrock":            [I.brush,          "rock"],
    "glamrock":           [I.diamond,        "rock"],
    "britpop":            [I.umbrella,       "rock"],
    "madchester":         [I.umbrella,       "rock"],
    "grunge":             [I.pouring,        "rock"],
    "postgrunge":         [I.pouring,        "rock"],
    "noiserock":          [I.waveform,       "rock"],
    "slackerrock":        [I.coffee,         "rock"],
    "slowcore":           [I.candle,         "rock"],
    "sadcore":            [I.heartBroken,    "rock"],
    "emo":                [I.heartBroken,    "rock"],
    "midwestemo":         [I.heartBroken,    "rock"],
    "screamo":            [I.fire,           "metal"],
    "postpunk":           [I.city,           "rock"],
    "postpunkrevival":    [I.city,           "rock"],
    "punk":               [I.flash,          "rock"],
    "punkrock":           [I.flash,          "rock"],
    "poppunk":            [I.starFour,       "rock"],
    "skatepunk":          [I.sneaker,        "rock"],
    "anarchopunk":        [I.fire,           "rock"],
    "garagerevival":      [I.amplifier,      "rock"],
    "rockandroll":        [I.guitarElectric, "rock"],
    "rockabilly":         [I.carSports,      "rock"],
    "psychobilly":        [I.skull,          "rock"],
    "janglepop":          [I.bell,           "rock"],
    "c86":                [I.cassette,       "rock"],
    "jrock":              [I.guitarElectric, "rock"],
    "visualkei":          [I.dramaMasks,     "rock"],

    // ---- Metal & Hardcore ----
    "metal":              [I.skull,          "metal"],
    "heavymetal":         [I.skull,          "metal"],
    "alternativemetal":   [I.anvil,          "metal"],
    "altmetal":           [I.anvil,          "metal"],
    "numetal":            [I.biohazard,      "metal"],
    "thrashmetal":        [I.swordCross,     "metal"],
    "thrash":             [I.swordCross,     "metal"],
    "speedmetal":         [I.lightning,      "metal"],
    "powermetal":         [I.sword,          "metal"],
    "symphonicmetal":     [I.castle,         "metal"],
    "folkmetal":          [I.axe,            "metal"],
    "vikingmetal":        [I.shield,         "metal"],
    "deathmetal":         [I.skullCross,     "metal"],
    "melodicdeathmetal":  [I.skullCross,     "metal"],
    "technicaldeathmetal":[I.skullCross,     "metal"],
    "blackmetal":         [I.coffin,         "metal"],
    "atmosphericblackmetal":[I.snowflake,    "metal"],
    "blackgaze":          [I.blurRadial,     "metal"],
    "doommetal":          [I.coffin,         "metal"],
    "stonermetal":        [I.volcano,        "metal"],
    "sludgemetal":        [I.biohazard,      "metal"],
    "sludge":             [I.biohazard,      "metal"],
    "dronemetal":         [I.infinity,       "metal"],
    "postmetal":          [I.mountains,      "metal"],
    "progressivemetal":   [I.hexagonMulti,   "metal"],
    "progmetal":          [I.hexagonMulti,   "metal"],
    "djent":              [I.anvil,          "metal"],
    "groovemetal":        [I.hammer,         "metal"],
    "gothicmetal":        [I.bat,            "metal"],
    "industrialmetal":    [I.factory,        "metal"],
    "metalcore":          [I.fire,           "metal"],
    "deathcore":          [I.skullCross,     "metal"],
    "mathcore":           [I.hexagonMulti,   "metal"],
    "hardcore":           [I.fire,           "metal"],
    "hardcorepunk":       [I.fire,           "metal"],
    "posthardcore":       [I.fire,           "metal"],
    "grindcore":          [I.radioactive,    "metal"],
    "crustpunk":          [I.skull,          "metal"],
    "crossoverthrash":    [I.swordCross,     "metal"],

    // ---- Shoegaze, Psychedelic, Gothic, Darkwave & Trip Hop ----
    "shoegaze":           [I.blurRadial,     "shoegaze"],
    "nugaze":             [I.blurRadial,     "shoegaze"],
    "dreamgaze":          [I.blur,           "shoegaze"],
    "psychedelic":        [I.mushroom,       "shoegaze"],
    "psychedelicrock":    [I.mushroom,       "shoegaze"],
    "psychrock":          [I.mushroom,       "shoegaze"],
    "psychedelicpop":     [I.mushroom,       "shoegaze"],
    "psychedelicfolk":    [I.mushroom,       "shoegaze"],
    "psychedelicsoul":    [I.eye,            "shoegaze"],
    "neopsychedelia":     [I.eye,            "shoegaze"],
    "acidrock":           [I.eye,            "shoegaze"],
    "goth":               [I.bat,            "shoegaze"],
    "gothic":             [I.bat,            "shoegaze"],
    "gothicrock":         [I.bat,            "shoegaze"],
    "deathrock":          [I.spider,         "shoegaze"],
    "darkwave":           [I.moonWaning,     "shoegaze"],
    "coldwave":           [I.snowflake,      "shoegaze"],
    "minimalwave":        [I.squareWave,     "shoegaze"],
    "etherealwave":       [I.shimmer,        "shoegaze"],
    "witchhouse":         [I.ghost,          "shoegaze"],
    "triphop":            [I.fog,            "shoegaze"],
    "synthwave":          [I.cassette,       "shoegaze"],
    "retrowave":          [I.cassette,       "shoegaze"],
    "outrun":             [I.carSports,      "shoegaze"],
    "darksynth":          [I.devil,          "shoegaze"],
    "dungeonsynth":       [I.magicStaff,     "shoegaze"],
    "ghostbox":           [I.ghost,          "shoegaze"],
    "hauntology":         [I.ghost,          "shoegaze"],

    // ---- Pop, Dream Pop, Synth-Pop, New Wave & Chillwave ----
    "pop":                [I.starShooting,   "dreampop"],
    "dreampop":           [I.night,          "dreampop"],
    "indiepop":           [I.shimmer,        "dreampop"],
    "bedroompop":         [I.bed,            "dreampop"],
    "artpop":             [I.palette,        "dreampop"],
    "baroquepop":         [I.pillar,         "dreampop"],
    "chamberpop":         [I.butterfly,      "dreampop"],
    "tweepop":            [I.tulip,          "dreampop"],
    "noisepop":           [I.blur,           "dreampop"],
    "powerpop":           [I.starFour,       "dreampop"],
    "poprock":            [I.starShooting,   "dreampop"],
    "synthpop":           [I.sineWave,       "dreampop"],
    "electropop":         [I.flare,          "dreampop"],
    "dancepop":           [I.partyPopper,    "dreampop"],
    "hyperpop":           [I.autoFix,        "dreampop"],
    "bubblegumpop":       [I.poppy,          "dreampop"],
    "sophistipop":        [I.cocktail,       "dreampop"],
    "sunshinepop":        [I.sunny,          "dreampop"],
    "teenpop":            [I.heart,          "dreampop"],
    "adultcontemporary":  [I.micVariant,     "dreampop"],
    "newwave":            [I.triangleWave,   "dreampop"],
    "newromantic":        [I.flower,         "dreampop"],
    "chillwave":          [I.sunset,         "dreampop"],
    "vaporwave":          [I.tvClassic,      "dreampop"],
    "futurefunk":         [I.sunglasses,     "dreampop"],
    "citypop":            [I.city,           "dreampop"],
    "shibuyakei":         [I.cityVariant,    "dreampop"],
    "jpop":               [I.flower,         "dreampop"],
    "kpop":               [I.starFour,       "dreampop"],
    "cpop":               [I.flower,         "dreampop"],
    "cantopop":           [I.city,           "dreampop"],
    "mandopop":           [I.flower,         "dreampop"],
    "europop":            [I.starShooting,   "dreampop"],
    "italodisco":         [I.disc,           "dreampop"],
    "disco":              [I.disc,           "dreampop"],
    "nudisco":            [I.disc,           "dreampop"],
    "frenchpop":          [I.wine,           "dreampop"],
    "chanson":            [I.wine,           "dreampop"],
    "schlager":           [I.partyPopper,    "dreampop"],
    "kayokyoku":          [I.radio,          "dreampop"],
    "latinpop":           [I.chili,          "dreampop"],

    // ---- Electronic, Club, House, Techno & Bass ----
    "electronic":         [I.lightning,      "electronic"],
    "electronica":        [I.chip,           "electronic"],
    "edm":                [I.equalizer,      "electronic"],
    "electro":            [I.sawtoothWave,   "electronic"],
    "electroclash":       [I.flare,          "electronic"],
    "electrohouse":       [I.equalizer,      "electronic"],
    "idm":                [I.brain,          "electronic"],
    "braindance":         [I.brain,          "electronic"],
    "glitch":             [I.memory,         "electronic"],
    "glitchhop":          [I.memory,         "electronic"],
    "chiptune":           [I.spaceInvaders,  "electronic"],
    "8bit":               [I.gameBoy,        "electronic"],
    "bitpop":             [I.gameBoy,        "electronic"],
    "nintendocore":       [I.gameBoy,        "electronic"],
    "house":              [I.speaker,        "electronic"],
    "deephouse":          [I.disc,           "electronic"],
    "microhouse":         [I.pulse,          "electronic"],
    "techhouse":          [I.tune,           "electronic"],
    "progressivehouse":   [I.waves,          "electronic"],
    "acidhouse":          [I.cool,           "electronic"],
    "frenchhouse":        [I.sunglasses,     "electronic"],
    "tropicalhouse":      [I.palmTree,       "electronic"],
    "outsiderhouse":      [I.cassette,       "electronic"],
    "lofihouse":          [I.cassette,       "electronic"],
    "futurehouse":        [I.rocket,         "electronic"],
    "basshouse":          [I.clefBass,       "electronic"],
    "chicagohouse":       [I.city,           "electronic"],
    "techno":             [I.cogs,           "electronic"],
    "minimaltechno":      [I.squareWave,     "electronic"],
    "minimal":            [I.squareWave,     "electronic"],
    "detroittechno":      [I.robot,          "electronic"],
    "acidtechno":         [I.flask,          "electronic"],
    "dubtechno":          [I.fog,            "electronic"],
    "industrialtechno":   [I.factory,        "electronic"],
    "hardtechno":         [I.hammer,         "electronic"],
    "trance":             [I.orbit,          "electronic"],
    "psytrance":          [I.alien,          "electronic"],
    "goatrance":          [I.alien,          "electronic"],
    "progressivetrance":  [I.orbit,          "electronic"],
    "eurodance":          [I.partyPopper,    "electronic"],
    "dance":              [I.ballroom,       "electronic"],
    "club":               [I.speakerMulti,   "electronic"],
    "deconstructedclub":  [I.atom,           "electronic"],
    "breakbeat":          [I.equalizer,      "electronic"],
    "bigbeat":            [I.boombox,        "electronic"],
    "breakcore":          [I.weatherBolt,    "electronic"],
    "drumandbass":        [I.clefBass,       "electronic"],
    "dnb":                [I.clefBass,       "electronic"],
    "liquiddnb":          [I.water,          "electronic"],
    "liquidfunc":         [I.water,          "electronic"],
    "jungle":             [I.leaf,           "electronic"],
    "footwork":           [I.sneaker,        "electronic"],
    "juke":               [I.sneaker,        "electronic"],
    "dubstep":            [I.speakerMulti,   "electronic"],
    "brostep":            [I.speakerMulti,   "electronic"],
    "futurebass":         [I.shimmer,        "electronic"],
    "futuregarage":       [I.headphones,     "electronic"],
    "ukgarage":           [I.speakerMulti,   "electronic"],
    "2step":              [I.sneaker,        "electronic"],
    "grime":              [I.cityVariant,    "electronic"],
    "ukfunky":            [I.sunglasses,     "electronic"],
    "industrial":         [I.factory,        "electronic"],
    "ebm":                [I.cogs,           "electronic"],
    "aggrotech":          [I.radioactive,    "electronic"],
    "gabber":             [I.hammer,         "electronic"],
    "hardstyle":          [I.lightning,      "electronic"],
    "happyhardcore":      [I.happy,          "electronic"],
    "nightcore":          [I.owl,            "electronic"],
    "wonky":              [I.ufo,            "electronic"],
    "bassmusic":          [I.clefBass,       "electronic"],
    "leftfield":          [I.compass,        "electronic"],
    "berlinschool":       [I.sineWave,       "electronic"],
    "kosmischemusik":     [I.orbit,          "electronic"],
    "progressiveelectronic":[I.telescope,    "electronic"],

    // ---- Ambient, Chill, Downtempo, Drone & Lo-Fi ----
    "ambient":            [I.cloud,          "ambient"],
    "ambienthouse":       [I.waves,          "ambient"],
    "ambienttechno":      [I.cloud,          "ambient"],
    "ambientpop":         [I.cloud,          "ambient"],
    "ambientfolk":        [I.leaf,           "ambient"],
    "darkambient":        [I.moonFull,       "ambient"],
    "spaceambient":       [I.spaceStation,   "ambient"],
    "spacemusic":         [I.telescope,      "ambient"],
    "drone":              [I.infinity,       "ambient"],
    "kankyoongaku":       [I.spa,            "ambient"],
    "environmental":      [I.spa,            "ambient"],
    "newage":             [I.yinYang,        "ambient"],
    "meditation":         [I.meditation,     "ambient"],
    "healing":            [I.meditation,     "ambient"],
    "sleep":              [I.bed,            "ambient"],
    "nature":             [I.pineTree,       "ambient"],
    "fieldrecordings":    [I.microphone,     "ambient"],
    "soundscape":         [I.windy,          "ambient"],
    "chillout":           [I.sofa,           "ambient"],
    "chill":              [I.sofa,           "ambient"],
    "downtempo":          [I.candle,         "ambient"],
    "lofi":               [I.coffee,         "ambient"],
    "lofihiphop":         [I.coffee,         "ambient"],
    "lofibeats":          [I.coffee,         "ambient"],
    "chillhop":           [I.tea,            "ambient"],
    "lounge":             [I.cocktail,       "ambient"],
    "easylistening":      [I.tea,            "ambient"],
    "exotica":            [I.island,         "ambient"],
    "balearic":           [I.beach,          "ambient"],
    "psybient":           [I.crystalBall,    "ambient"],
    "psychill":           [I.crystalBall,    "ambient"],
    "illbient":           [I.fog,            "ambient"],
    "lowercase":          [I.feather,        "ambient"],

    // ---- Hip-Hop, Rap & Urban ----
    "hiphop":             [I.boombox,        "hiphop"],
    "rap":                [I.micVariant,     "hiphop"],
    "trap":               [I.diamond,        "hiphop"],
    "boombap":            [I.boombox,        "hiphop"],
    "conscioushiphop":    [I.brain,          "hiphop"],
    "alternativehiphop":  [I.headphones,     "hiphop"],
    "experimentalhiphop": [I.flask,          "hiphop"],
    "abstracthiphop":     [I.palette,        "hiphop"],
    "jazzrap":            [I.saxophone,      "hiphop"],
    "cloudrap":           [I.cloud,          "hiphop"],
    "emorap":             [I.heartBroken,    "hiphop"],
    "gangstarap":         [I.crown,          "hiphop"],
    "westcoasthiphop":    [I.palmTree,       "hiphop"],
    "eastcoasthiphop":    [I.city,           "hiphop"],
    "southernhiphop":     [I.carSports,      "hiphop"],
    "drill":              [I.cityVariant,    "hiphop"],
    "phonk":              [I.carSports,      "hiphop"],
    "instrumentalhiphop": [I.recordPlayer,   "hiphop"],
    "turntablism":        [I.recordPlayer,   "hiphop"],
    "plunderphonics":     [I.cassette,       "hiphop"],
    "beats":              [I.equalizer,      "hiphop"],
    "oldschoolhiphop":    [I.boombox,        "hiphop"],
    "crunk":              [I.fire,           "hiphop"],
    "rage":               [I.lightning,      "hiphop"],

    // ---- Jazz, Blues, Soul, Funk & R&B ----
    "jazz":               [I.saxophone,      "jazz"],
    "smoothjazz":         [I.cocktail,       "jazz"],
    "bebop":              [I.trumpet,        "jazz"],
    "hardbop":            [I.trumpet,        "jazz"],
    "cooljazz":           [I.sunglasses,     "jazz"],
    "modaljazz":          [I.compassRose,    "jazz"],
    "freejazz":           [I.atom,           "jazz"],
    "avantgardejazz":     [I.flask,          "jazz"],
    "spiritualjazz":      [I.yinYang,        "jazz"],
    "jazzfusion":         [I.lightning,      "jazz"],
    "fusion":             [I.atom,           "jazz"],
    "acidjazz":           [I.saxophone,      "jazz"],
    "nujazz":             [I.headphones,     "jazz"],
    "darkjazz":           [I.fedora,         "jazz"],
    "swing":              [I.ballroom,       "jazz"],
    "bigband":            [I.bugle,          "jazz"],
    "ragtime":            [I.piano,          "jazz"],
    "gypsyjazz":          [I.guitarAcoustic, "jazz"],
    "latinjazz":          [I.chili,          "jazz"],
    "bossanova":          [I.palmTree,       "jazz"],
    "blues":              [I.guitarAcoustic, "jazz"],
    "electricblues":      [I.guitarElectric, "jazz"],
    "deltablues":         [I.road,           "jazz"],
    "chicagoblues":       [I.city,           "jazz"],
    "soul":               [I.heart,          "jazz"],
    "neosoul":            [I.heart,          "jazz"],
    "motown":             [I.recordPlayer,   "jazz"],
    "rnb":                [I.heart,          "jazz"],
    "contemporaryrnb":    [I.heart,          "jazz"],
    "alternativernb":     [I.moonWaning,     "jazz"],
    "funk":               [I.sunglasses,     "jazz"],
    "pfunk":              [I.ufo,            "jazz"],
    "boogie":             [I.disc,           "jazz"],
    "gospel":             [I.church,         "jazz"],
    "doowop":             [I.microphone,     "jazz"],

    // ---- Classical, Orchestral & Instrumental ----
    "classical":          [I.clefTreble,     "classical"],
    "baroque":            [I.pillar,         "classical"],
    "romantic":           [I.violin,         "classical"],
    "modernclassical":    [I.piano,          "classical"],
    "contemporaryclassical":[I.piano,        "classical"],
    "neoclassical":       [I.violin,         "classical"],
    "minimalism":         [I.metronome,      "classical"],
    "orchestral":         [I.violin,         "classical"],
    "symphony":           [I.violin,         "classical"],
    "chamber":            [I.violin,         "classical"],
    "chambermusic":       [I.violin,         "classical"],
    "opera":              [I.dramaMasks,     "classical"],
    "choral":             [I.church,         "classical"],
    "gregorian":          [I.church,         "classical"],
    "medieval":           [I.castle,         "classical"],
    "renaissance":        [I.castle,         "classical"],
    "piano":              [I.piano,          "classical"],
    "solopiano":          [I.piano,          "classical"],
    "organ":              [I.church,         "classical"],
    "instrumental":       [I.piano,          "classical"],
    "acoustic":           [I.guitarAcoustic, "classical"],
    "guitar":             [I.guitarAcoustic, "classical"],
    "strings":            [I.violin,         "classical"],

    // ---- Soundtrack, Film, Anime & Games ----
    "soundtrack":         [I.filmstrip,      "soundtrack"],
    "ost":                [I.filmstrip,      "soundtrack"],
    "score":              [I.movieOpen,      "soundtrack"],
    "filmscore":          [I.movieOpen,      "soundtrack"],
    "filmmusic":          [I.filmstrip,      "soundtrack"],
    "cinematic":          [I.movieOpen,      "soundtrack"],
    "tv":                 [I.tvClassic,      "soundtrack"],
    "television":         [I.tvClassic,      "soundtrack"],
    "anime":              [I.starShooting,   "soundtrack"],
    "animesoundtrack":    [I.starShooting,   "soundtrack"],
    "videogame":          [I.gamepad,        "soundtrack"],
    "videogamemusic":     [I.gamepad,        "soundtrack"],
    "vgm":                [I.gamepad,        "soundtrack"],
    "gamesoundtrack":     [I.gamepad,        "soundtrack"],
    "game":               [I.gamepad,        "soundtrack"],
    "musical":            [I.dramaMasks,     "soundtrack"],
    "broadway":           [I.dramaMasks,     "soundtrack"],
    "stageandscreen":     [I.dramaMasks,     "soundtrack"],
    "librarymusic":       [I.book,           "soundtrack"],

    // ---- Folk, Country, Americana & World ----
    "folk":               [I.guitarAcoustic, "folk"],
    "indiefolk":          [I.forest,         "folk"],
    "contemporaryfolk":   [I.campfire,       "folk"],
    "traditionalfolk":    [I.pineTree,       "folk"],
    "freakfolk":          [I.mushroom,       "folk"],
    "neofolk":            [I.owl,            "folk"],
    "darkfolk":           [I.owl,            "folk"],
    "chamberfolk":        [I.violin,         "folk"],
    "singersongwriter":   [I.feather,        "folk"],
    "americana":          [I.road,           "folk"],
    "country":            [I.horseshoe,      "folk"],
    "altcountry":         [I.cactus,         "folk"],
    "outlawcountry":      [I.horseshoe,      "folk"],
    "bluegrass":          [I.campfire,       "folk"],
    "celtic":             [I.clover,         "folk"],
    "irish":              [I.clover,         "folk"],
    "nordic":             [I.snowflake,      "folk"],
    "seashanty":          [I.anchor,         "folk"],
    "world":              [I.earth,          "folk"],
    "worldmusic":         [I.earth,          "folk"],
    "reggae":             [I.sunny,          "folk"],
    "rootsreggae":        [I.leaf,           "folk"],
    "dub":                [I.waves,          "folk"],
    "ska":                [I.trumpet,        "folk"],
    "rocksteady":         [I.island,         "folk"],
    "dancehall":          [I.speaker,        "folk"],
    "afrobeat":           [I.sunny,          "folk"],
    "afrobeats":          [I.sunny,          "folk"],
    "afropop":            [I.earth,          "folk"],
    "amapiano":           [I.piano,          "folk"],
    "highlife":           [I.palmTree,       "folk"],
    "latin":              [I.chili,          "folk"],
    "salsa":              [I.chili,          "folk"],
    "samba":              [I.partyPopper,    "folk"],
    "mpb":                [I.palmTree,       "folk"],
    "tropicalia":         [I.palmTree,       "folk"],
    "cumbia":             [I.chili,          "folk"],
    "tango":              [I.ballroom,       "folk"],
    "flamenco":           [I.guitarAcoustic, "folk"],
    "reggaeton":          [I.fire,           "folk"],
    "bachata":            [I.heart,          "folk"],
    "mariachi":           [I.trumpet,        "folk"],
    "bolero":             [I.heart,          "folk"],
    "calypso":            [I.island,         "folk"],
    "middleeastern":      [I.mosque,         "folk"],
    "arabic":             [I.mosque,         "folk"],
    "indian":             [I.spa,            "folk"],
    "bollywood":          [I.filmstrip,      "folk"],
    "enka":               [I.leafMaple,      "folk"],
    "traditional":        [I.earth,          "folk"],
    "polka":              [I.mug,            "folk"],
    "klezmer":            [I.violin,         "folk"],
    "balkan":             [I.trumpet,        "folk"],

    // ---- Experimental, Avant-Garde, Noise & Spoken ----
    "experimental":       [I.flask,          "experimental"],
    "avantgarde":         [I.atom,           "experimental"],
    "noise":              [I.waveform,       "experimental"],
    "harshnoise":         [I.radioactive,    "experimental"],
    "powerelectronics":   [I.radioactive,    "experimental"],
    "musiqueconcrete":    [I.tuneVertical,   "experimental"],
    "soundcollage":       [I.palette,        "experimental"],
    "electroacoustic":    [I.sineWave,       "experimental"],
    "microtonal":         [I.tune,           "experimental"],
    "outsider":           [I.alien,          "experimental"],
    "spokenword":         [I.book,           "experimental"],
    "poetry":             [I.feather,        "experimental"],
    "audiobook":          [I.book,           "experimental"],
    "podcast":            [I.podcast,        "experimental"],
    "radio":              [I.radio,          "experimental"],
    "comedy":             [I.happy,          "experimental"],
    "holiday":            [I.snowflake,      "folk"],
    "christmas":          [I.snowflake,      "folk"],
    "children":           [I.musicBox,       "dreampop"],
    "lullaby":            [I.moonWaning,     "ambient"],
    "acousticpop":        [I.guitarAcoustic, "dreampop"],
    "cabaret":            [I.dramaMasks,     "experimental"],
    "darkcabaret":        [I.dramaMasks,     "shoegaze"],
    "steampunk":          [I.cogs,           "rock"],
    "cyberpunk":          [I.robot,          "electronic"]
};

// Ordered keyword fallbacks for unseen compound genres (e.g. "Prexic Rock",
// "Atmospheric Doom", "Cyber Synth", "Acoustic Indie", "Anime OST")
const KEYWORDS = [
    ["shoegaze",      I.blurRadial,     "shoegaze"],
    ["gaze",          I.blurRadial,     "shoegaze"],
    ["black metal",   I.coffin,         "metal"],
    ["death metal",   I.skullCross,     "metal"],
    ["doom",          I.coffin,         "metal"],
    ["thrash",        I.swordCross,     "metal"],
    ["metalcore",     I.fire,           "metal"],
    ["deathcore",     I.skullCross,     "metal"],
    ["hardcore",      I.fire,           "metal"],
    ["grind",         I.radioactive,    "metal"],
    ["sludge",        I.biohazard,      "metal"],
    ["metal",         I.skull,          "metal"],
    ["psychedelic",   I.mushroom,       "shoegaze"],
    ["psych",         I.mushroom,       "shoegaze"],
    ["goth",          I.bat,            "shoegaze"],
    ["darkwave",      I.moonWaning,     "shoegaze"],
    ["coldwave",      I.snowflake,      "shoegaze"],
    ["synthwave",     I.cassette,       "shoegaze"],
    ["retrowave",     I.cassette,       "shoegaze"],
    ["vaporwave",     I.tvClassic,      "dreampop"],
    ["chillwave",     I.sunset,         "dreampop"],
    ["new wave",      I.triangleWave,   "dreampop"],
    ["dream pop",     I.night,          "dreampop"],
    ["dream",         I.night,          "dreampop"],
    ["synth",         I.sineWave,       "dreampop"],
    ["wave",          I.waves,          "shoegaze"],
    ["post punk",     I.city,           "rock"],
    ["post rock",     I.mountains,      "rock"],
    ["punk",          I.flash,          "rock"],
    ["grunge",        I.pouring,        "rock"],
    ["emo",           I.heartBroken,    "rock"],
    ["prog",          I.hexagonMulti,   "rock"],
    ["rock",          I.guitarElectric, "rock"],
    ["chiptune",      I.spaceInvaders,  "electronic"],
    ["8bit",          I.gameBoy,        "electronic"],
    ["game",          I.gamepad,        "soundtrack"],
    ["soundtrack",    I.filmstrip,      "soundtrack"],
    ["score",         I.movieOpen,      "soundtrack"],
    ["ost",           I.filmstrip,      "soundtrack"],
    ["anime",         I.starShooting,   "soundtrack"],
    ["film",          I.filmstrip,      "soundtrack"],
    ["cinema",        I.movieOpen,      "soundtrack"],
    ["musical",       I.dramaMasks,     "soundtrack"],
    ["ambient",       I.cloud,          "ambient"],
    ["drone",         I.infinity,       "ambient"],
    ["lofi",          I.coffee,         "ambient"],
    ["chill",         I.sofa,           "ambient"],
    ["downtempo",     I.candle,         "ambient"],
    ["lounge",        I.cocktail,       "ambient"],
    ["meditat",       I.meditation,     "ambient"],
    ["new age",       I.yinYang,        "ambient"],
    ["sleep",         I.bed,            "ambient"],
    ["trip hop",      I.fog,            "shoegaze"],
    ["hip hop",       I.boombox,        "hiphop"],
    ["hiphop",        I.boombox,        "hiphop"],
    ["rap",           I.micVariant,     "hiphop"],
    ["trap",          I.diamond,        "hiphop"],
    ["phonk",         I.carSports,      "hiphop"],
    ["drill",         I.cityVariant,    "hiphop"],
    ["drum and bass", I.clefBass,       "electronic"],
    ["dnb",           I.clefBass,       "electronic"],
    ["jungle",        I.leaf,           "electronic"],
    ["dubstep",       I.speakerMulti,   "electronic"],
    ["garage",        I.headphones,     "electronic"],
    ["breakbeat",     I.equalizer,      "electronic"],
    ["break",         I.equalizer,      "electronic"],
    ["house",         I.disc,           "electronic"],
    ["techno",        I.cogs,           "electronic"],
    ["trance",        I.orbit,          "electronic"],
    ["industrial",    I.factory,        "electronic"],
    ["glitch",        I.memory,         "electronic"],
    ["electro",       I.lightning,      "electronic"],
    ["disco",         I.disc,           "dreampop"],
    ["dance",         I.ballroom,       "electronic"],
    ["club",          I.speakerMulti,   "electronic"],
    ["bass",          I.clefBass,       "electronic"],
    ["rave",          I.flare,          "electronic"],
    ["jazz",          I.saxophone,      "jazz"],
    ["bossa",         I.palmTree,       "jazz"],
    ["swing",         I.ballroom,       "jazz"],
    ["blues",         I.guitarAcoustic, "jazz"],
    ["soul",          I.heart,          "jazz"],
    ["rnb",           I.heart,          "jazz"],
    ["funk",          I.sunglasses,     "jazz"],
    ["gospel",        I.church,         "jazz"],
    ["classical",     I.clefTreble,     "classical"],
    ["baroque",       I.pillar,         "classical"],
    ["orchestr",      I.violin,         "classical"],
    ["symphon",       I.violin,         "classical"],
    ["chamber",       I.violin,         "classical"],
    ["opera",         I.dramaMasks,     "classical"],
    ["choral",        I.church,         "classical"],
    ["piano",         I.piano,          "classical"],
    ["violin",        I.violin,         "classical"],
    ["string",        I.violin,         "classical"],
    ["instrumental",  I.piano,          "classical"],
    ["folk",          I.guitarAcoustic, "folk"],
    ["country",       I.horseshoe,      "folk"],
    ["bluegrass",     I.campfire,       "folk"],
    ["americana",     I.road,           "folk"],
    ["celtic",        I.clover,         "folk"],
    ["reggae",        I.sunny,          "folk"],
    ["dub",           I.waves,          "folk"],
    ["ska",           I.trumpet,        "folk"],
    ["afro",          I.sunny,          "folk"],
    ["latin",         I.chili,          "folk"],
    ["salsa",         I.chili,          "folk"],
    ["samba",         I.partyPopper,    "folk"],
    ["cumbia",        I.chili,          "folk"],
    ["tango",         I.ballroom,       "folk"],
    ["flamenco",      I.guitarAcoustic, "folk"],
    ["world",         I.earth,          "folk"],
    ["acoustic",      I.guitarAcoustic, "folk"],
    ["pop",           I.starShooting,   "dreampop"],
    ["indie",         I.amplifier,      "rock"],
    ["noise",         I.waveform,       "experimental"],
    ["avant",         I.atom,           "experimental"],
    ["experiment",    I.flask,          "experimental"],
    ["spoken",        I.book,           "experimental"],
    ["podcast",       I.podcast,        "experimental"],
    ["comedy",        I.happy,          "experimental"],
    ["space",         I.rocket,         "ambient"],
    ["minimal",       I.squareWave,     "electronic"],
    ["beat",          I.equalizer,      "hiphop"]
];

const _cache = ({});

function resolve(name) {
    const raw = String(name || "");
    if (_cache[raw] !== undefined)
        return _cache[raw];
    const words = _normWords(raw);
    let res = null;
    if (words === "") {
        res = { glyph: String.fromCodePoint(I.musicNote), family: "", code: I.musicNote };
    } else {
        const key = _compact(words);
        const exact = EXACT[key];
        if (exact) {
            res = { glyph: String.fromCodePoint(exact[0]), family: exact[1], code: exact[0] };
        } else {
            // Check keywords against both spaced words and compact key
            const padded = " " + words + " ";
            for (let k = 0; k < KEYWORDS.length; k++) {
                const kw = KEYWORDS[k][0];
                if (padded.indexOf(" " + kw + " ") >= 0 || words.indexOf(kw) >= 0 || key.indexOf(kw.replace(/\s+/g, "")) >= 0) {
                    res = { glyph: String.fromCodePoint(KEYWORDS[k][1]), family: KEYWORDS[k][2], code: KEYWORDS[k][1] };
                    break;
                }
            }
            if (!res)
                res = { glyph: String.fromCodePoint(I.musicNote), family: "other", code: I.musicNote };
        }
    }
    _cache[raw] = res;
    return res;
}

function glyph(name) {
    return resolve(name).glyph;
}

function family(name) {
    return resolve(name).family;
}

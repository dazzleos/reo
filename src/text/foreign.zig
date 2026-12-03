//! Words of another language in English, said in that language: Māori
//! words in New Zealand English, and Spanish words in any English. (eSpeak
//! NG's dictionaries mark only some words of other languages; these are
//! found by their letters, and for Māori, by a list and by their shape.)

const std = @import("std");
const Language = @import("languages.zig").Language;

/// The dictionary name of the language `word` (lower case UTF-8) is in, if
/// a speaker of `speaker` would say it in another language.
pub fn languageOf(speaker: Language, word: []const u8) ?[]const u8 {
    if (!speaker.isEnglish()) return null;
    if (speaker == .en_nz and isMaori(word)) return "mi";
    if (isSpanish(word)) return "es";
    return null;
}

/// A word with Spanish's ñ, or with its á, í, ó or ú and no letter Spanish
/// has not (Czech's Dvořák has ř). Not é alone, which is French as often
/// (English's café), nor ü, which is German as often (über).
fn isSpanish(word: []const u8) bool {
    var accented = false;
    var it = std.unicode.Utf8View.initUnchecked(word).iterator();
    while (it.nextCodepoint()) |c| switch (c) {
        'ñ', 'Ñ' => return true,
        'á', 'í', 'ó', 'ú', 'Á', 'Í', 'Ó', 'Ú' => accented = true,
        'a'...'z', 'A'...'Z', 'é', 'É', 'ü', 'Ü', '\'', '-' => {},
        else => return false,
    };
    return accented;
}

/// A Māori word: one with a macron, one of `maori_words`, or one long
/// enough, of Māori's letters and in its shape, to be no English word.
fn isMaori(word: []const u8) bool {
    var it = std.unicode.Utf8View.initUnchecked(word).iterator();
    while (it.nextCodepoint()) |c| switch (c) {
        'ā', 'ē', 'ī', 'ō', 'ū', 'Ā', 'Ē', 'Ī', 'Ō', 'Ū' => return true,
        else => {},
    };
    if (maori_words.has(word)) return true;
    return maoriShaped(word) >= 4;
}

/// How many vowels `word` has if it is in Māori's shape (its letters,
/// each consonant, or wh or ng, before a vowel, ending in a vowel), or 0.
fn maoriShaped(word: []const u8) usize {
    var vowels: usize = 0;
    var i: usize = 0;
    while (i < word.len) {
        const c = word[i];
        if (std.mem.indexOfScalar(u8, "aeiou", c) != null) {
            vowels += 1;
            i += 1;
            continue;
        }
        // A consonant: wh, ng or one of Māori's, then a vowel.
        const n: usize = if ((c == 'w' and next(word, i) == 'h') or (c == 'n' and next(word, i) == 'g')) 2 else if (std.mem.indexOfScalar(u8, "hkmnprtw", c) != null) 1 else return 0;
        if (i + n >= word.len or std.mem.indexOfScalar(u8, "aeiou", word[i + n]) == null) return 0;
        i += n;
    }
    return vowels;
}

fn next(word: []const u8, i: usize) u8 {
    return if (i + 1 < word.len) word[i + 1] else 0;
}

/// Māori words used in New Zealand English, without the macrons they are
/// often written without (those written with them are found by them), and
/// the names of places and iwi. Words that are English words too (mate,
/// puke) are left out, and so are those too short to tell (a, e).
const maori_words: std.StaticStringMap(void) = .initComptime(.{
    // Greetings and everyday words.
    .{"kia"},      .{"ora"},       .{"tena"},     .{"koe"},       .{"koutou"},    .{"korua"},
    .{"katoa"},    .{"morena"},    .{"haere"},    .{"mai"},       .{"nau"},       .{"ra"},
    .{"ka"},       .{"pai"},       .{"kite"},     .{"ano"},       .{"te"},        .{"nga"},
    .{"mihi"},     .{"nui"},       .{"aroha"},    .{"whanau"},    .{"hapu"},      .{"iwi"},
    .{"marae"},    .{"hui"},       .{"hikoi"},    .{"kai"},       .{"wai"},       .{"whare"},
    .{"whenua"},   .{"moana"},     .{"maunga"},   .{"awa"},       .{"motu"},      .{"rangi"},
    .{"reo"},      .{"maori"},     .{"pakeha"},   .{"aotearoa"},  .{"tangata"},   .{"wahine"},
    .{"tane"},     .{"tamariki"},  .{"mokopuna"}, .{"kuia"},      .{"koro"},      .{"kaumatua"},
    .{"rangatahi"}, .{"rangatira"}, .{"tohunga"}, .{"mana"},      .{"mauri"},     .{"wairua"},
    .{"tapu"},     .{"noa"},       .{"tikanga"},  .{"kaupapa"},   .{"kawa"},      .{"taonga"},
    .{"tangi"},    .{"tangihanga"}, .{"karakia"}, .{"waiata"},    .{"haka"},      .{"poi"},
    .{"hangi"},    .{"koha"},      .{"korero"},   .{"mahi"},      .{"puku"},      .{"utu"},
    .{"whakapapa"}, .{"whanaungatanga"}, .{"manaakitanga"}, .{"kaitiakitanga"}, .{"kaitiaki"}, .{"atua"},
    .{"matariki"}, .{"waka"},      .{"pounamu"},  .{"moko"},      .{"wero"},      .{"powhiri"},
    .{"tupuna"},   .{"tipuna"},    .{"rohe"},     .{"kainga"},    .{"puha"},      .{"kumara"},
    .{"paua"},     .{"kina"},      .{"pipi"},     .{"tuatua"},    .{"wharepaku"}, .{"wharekai"},
    .{"wharenui"}, .{"whakatauki"}, .{"whakairo"}, .{"raranga"}, .{"kapa"},      .{"ataahua"},
    .{"ahau"},     .{"tatou"},     .{"matou"},    .{"ratou"},     .{"tenei"},     .{"tera"},
    .{"pehea"},    .{"kei"},       .{"hea"},      .{"aha"},       .{"wai"},       .{"ingoa"},
    // Birds and trees.
    .{"kiwi"},     .{"tui"},       .{"kereru"},   .{"kea"},       .{"kaka"},      .{"kakapo"},
    .{"takahe"},   .{"pukeko"},    .{"weka"},     .{"moa"},       .{"ruru"},      .{"piwakawaka"},
    .{"kauri"},    .{"rimu"},      .{"totara"},   .{"pohutukawa"}, .{"kowhai"},   .{"harakeke"},
    .{"ponga"},    .{"nikau"},     .{"manuka"},   .{"kanuka"},    .{"karaka"},    .{"puriri"},
    .{"kahikatea"}, .{"matai"},    .{"miro"},     .{"tawa"},
    // Places.
    .{"tamaki"},   .{"makaurau"},  .{"whangarei"}, .{"tauranga"}, .{"rotorua"},   .{"taupo"},
    .{"whanganui"}, .{"taranaki"}, .{"ruapehu"},  .{"tongariro"}, .{"ngauruhoe"}, .{"waikato"},
    .{"waitangi"}, .{"waitemata"}, .{"hokianga"}, .{"kaikoura"},  .{"kaitaia"},   .{"whakatane"},
    .{"whakaari"}, .{"paraparaumu"}, .{"otautahi"}, .{"otepoti"}, .{"papaioea"},  .{"porirua"},
    .{"hauraki"},  .{"manukau"},   .{"onehunga"}, .{"takapuna"},  .{"papakura"},  .{"mangere"},
    .{"otahuhu"},  .{"timaru"},    .{"oamaru"},   .{"waimakariri"}, .{"wanaka"},  .{"rakiura"},
    .{"aoraki"},   .{"tekapo"},    .{"pukaki"},   .{"matamata"},  .{"kirikiriroa"}, .{"tairawhiti"},
    .{"ahuriri"},  .{"heretaunga"}, .{"wairarapa"}, .{"kapiti"},  .{"horowhenua"}, .{"manawatu"},
    .{"hawera"},   .{"opunake"},   .{"waitara"},  .{"kawhia"},    .{"whitianga"}, .{"tairua"},
    .{"pauanui"},  .{"waihi"},     .{"katikati"}, .{"maketu"},    .{"ohope"},     .{"opotiki"},
    .{"ngaruawahia"}, .{"tuakau"}, .{"pukekohe"}, .{"waiuku"},    .{"kaipara"},   .{"kerikeri"},
    .{"paihia"},   .{"kawakawa"},  .{"kaikohe"},  .{"mangonui"},  .{"ahipara"},   .{"hokitika"},
    .{"punakaiki"}, .{"kaiapoi"},  .{"rangiora"}, .{"akaroa"},    .{"waimate"},   .{"temuka"},
    .{"waitaki"},  .{"wairoa"},    .{"mahia"},    .{"rangitoto"}, .{"waiheke"},   .{"aotea"},
    .{"tara"},     .{"whangaparaoa"}, .{"matakana"}, .{"mangawhai"}, .{"ruakaka"}, .{"waipu"},
    // Iwi.
    .{"ngati"},    .{"ngai"},      .{"ngapuhi"},  .{"tuhoe"},     .{"porou"},     .{"tainui"},
    .{"tahu"},     .{"kahungunu"}, .{"raukawa"},  .{"whatua"},    .{"arawa"},     .{"maniapoto"},
    .{"toa"},      .{"awa"},       .{"maru"},     .{"tuwharetoa"},
});

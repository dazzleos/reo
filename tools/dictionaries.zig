//! Reo's dictionaries (data/: eSpeak NG's, compiled), built into the
//! tools, so that a language is all they need to be told.
const reo = @import("reo");

pub const all = [_]reo.Dictionary{
    .{ .language = .mi, .data = @embedFile("mi_dict") },
    .{ .language = .es, .data = @embedFile("es_dict") },
    .{ .language = .fr, .data = @embedFile("fr_dict") },
    .{ .language = .de, .data = @embedFile("de_dict") },
    .{ .language = .pt_pt, .data = @embedFile("pt_dict") },
    .{ .language = .ar, .data = @embedFile("ar_dict") },
    .{ .language = .ja, .data = @embedFile("ja_dict") },
    .{ .language = .cmn, .data = @embedFile("cmn_dict") },
};

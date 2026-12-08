//! Reo's dictionaries (data/: eSpeak NG's, compiled), built into the
//! tools, so that a language is all they need to be told.
const reo = @import("reo");

pub const all = [_]reo.Dictionary{
    .{ .language = .mi, .data = @embedFile("mi_dict") },
    .{ .language = .hi, .data = @embedFile("hi_dict") },
    .{ .language = .mr, .data = @embedFile("mr_dict") },
    .{ .language = .bn, .data = @embedFile("bn_dict") },
    .{ .language = .te, .data = @embedFile("te_dict") },
    .{ .language = .ta, .data = @embedFile("ta_dict") },
    .{ .language = .ur, .data = @embedFile("ur_dict") },
    .{ .language = .pa, .data = @embedFile("pa_dict") },
    .{ .language = .gu, .data = @embedFile("gu_dict") },
    .{ .language = .ko, .data = @embedFile("ko_dict") },
    .{ .language = .ru, .data = @embedFile("ru_dict") },
    .{ .language = .uk, .data = @embedFile("uk_dict") },
    .{ .language = .tr, .data = @embedFile("tr_dict") },
    .{ .language = .vi, .data = @embedFile("vi_dict") },
    .{ .language = .id, .data = @embedFile("id_dict") },
    .{ .language = .it, .data = @embedFile("it_dict") },
    .{ .language = .fa, .data = @embedFile("fa_dict") },
    .{ .language = .es, .data = @embedFile("es_dict") },
    .{ .language = .fr, .data = @embedFile("fr_dict") },
    .{ .language = .de, .data = @embedFile("de_dict") },
    .{ .language = .pt_pt, .data = @embedFile("pt_dict") },
    .{ .language = .ar, .data = @embedFile("ar_dict") },
    .{ .language = .ja, .data = @embedFile("ja_dict") },
    .{ .language = .cmn, .data = @embedFile("cmn_dict") },
};

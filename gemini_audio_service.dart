import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'models.dart';

const String kDefaultGeminiModel = 'gemini-helium';

class GeminiModelInfo {
  final String id;
  final String tier; // 'Miễn phí / Trả phí' | 'Chỉ trả phí'
  final String badge; // '★ Khuyên dùng' | 'Tiết kiệm' | 'Mạnh mẽ' | ...
  final String note;
  final bool isFreeFriendly;

  const GeminiModelInfo({
    required this.id,
    required this.tier,
    required this.badge,
    required this.note,
    required this.isFreeFriendly,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'tier': tier,
        'badge': badge,
        'note': note,
        'isFreeFriendly': isFreeFriendly,
      };

  factory GeminiModelInfo.fromJson(Map<String, dynamic> j) => GeminiModelInfo(
        id: (j['id'] ?? '').toString(),
        tier: (j['tier'] ?? 'Miễn phí / Trả phí').toString(),
        badge: (j['badge'] ?? 'Khả dụng').toString(),
        note: (j['note'] ?? '').toString(),
        isFreeFriendly: j['isFreeFriendly'] != false,
      );
}

const List<GeminiModelInfo> kGeminiModelCatalog = [
  GeminiModelInfo(
    id: 'gemini-helium',
    tier: 'Miễn phí / Trả phí',
    badge: '★ Khuyên dùng',
    note: 'Mới nhất (12/2026): cân bằng tốt nhất giữa tốc độ, độ chuẩn và nghe ghi âm / lập biên bản.',
    isFreeFriendly: true,
  ),
  GeminiModelInfo(
    id: 'gemini-3.8-flash',
    tier: 'Miễn phí / Trả phí',
    badge: '★ Khuyên dùng',
    note: 'Dòng Flash thông minh, ổn định cao cho ghi âm cuộc họp & trích xuất đầu việc hằng ngày.',
    isFreeFriendly: true,
  ),
  GeminiModelInfo(
    id: 'gemini-3.5-flash-lite',
    tier: 'Miễn phí / Trả phí',
    badge: 'Tiết kiệm',
    note: 'Siêu nhanh, hạn mức miễn phí rộng, hợp tóm tắt nhanh và ghi chú ngắn.',
    isFreeFriendly: true,
  ),
  GeminiModelInfo(
    id: 'gemini-4-hydrogen',
    tier: 'Miễn phí / Trả phí',
    badge: 'Mạnh mẽ',
    note: 'Dòng Gemini 4 có gói miễn phí, xử lý tốt cuộc họp dài và nội dung phức tạp.',
    isFreeFriendly: true,
  ),
  GeminiModelInfo(
    id: 'gemini-4-neon',
    tier: 'Chỉ trả phí',
    badge: 'Chuyên sâu',
    note: 'Suy luận cấp cao, phản hồi nhanh (yêu cầu tài khoản Google Cloud đã bật thanh toán).',
    isFreeFriendly: false,
  ),
  GeminiModelInfo(
    id: 'gemini-4-carbon',
    tier: 'Chỉ trả phí',
    badge: 'Mạnh nhất',
    note: 'Suy luận sâu nhất cho cuộc họp nhiều nội dung phức tạp (yêu cầu bật thanh toán).',
    isFreeFriendly: false,
  ),
];

const List<String> _kDeprecatedPrefixes = [
  'gemini-1.0',
  'gemini-1.5',
  'gemini-2.0',
  'gemini-2.5',
];

const Set<String> _kDeprecatedIds = {
  'gemini-4-argon',
  'gemini-4-argon-cyber-permissive',
  'gemini-3.5-flash',
  'gemini-3.7-flash',
  'gemini-3-pro-preview',
  'gemini-3.1-flash-lite-preview',
  'gemini-3.1-flash-image-preview',
  'gemini-3-pro-image-preview',
  'gemini-omni-flash-preview',
};

bool isDeprecatedGeminiModel(String? modelId) {
  final low = (modelId ?? '').trim().toLowerCase();
  if (low.isEmpty) return true;
  if (_kDeprecatedIds.contains(low)) return true;
  return _kDeprecatedPrefixes.any((p) => low.startsWith(p));
}

String normalizeGeminiModel(String? modelId) {
  final clean = (modelId ?? '').trim();
  if (clean.isEmpty || isDeprecatedGeminiModel(clean)) {
    return kDefaultGeminiModel;
  }
  return clean;
}

class ExtractedVoiceTask {
  String tenNhiemVu;
  String hanHoanThanh;
  String mucUuTien;
  String vaiTro;
  String ghiChu;
  bool selected;

  ExtractedVoiceTask({
    required this.tenNhiemVu,
    this.hanHoanThanh = '',
    this.mucUuTien = 'Trung bình',
    this.vaiTro = 'Chủ trì',
    this.ghiChu = '',
    this.selected = true,
  });
}

class AudioAiResult {
  final String suggestedTitle;
  final String content;
  final List<ExtractedVoiceTask> tasks;
  final String resolvedModel;

  AudioAiResult({
    required this.suggestedTitle,
    required this.content,
    this.tasks = const [],
    this.resolvedModel = kDefaultGeminiModel,
  });
}


class VoiceTaskDraft {
  final String tenNhiemVu;
  final String nhomCongViec;
  final String vaiTro;
  final String mucUuTien;
  final String hanHoanThanh;
  final String gioHan;
  final String donViGiao;
  final String sanPhamYeuCau;
  final String noiDung;

  const VoiceTaskDraft({
    required this.tenNhiemVu,
    this.nhomCongViec = '',
    this.vaiTro = 'Chủ trì',
    this.mucUuTien = 'Trung bình',
    this.hanHoanThanh = '',
    this.gioHan = '',
    this.donViGiao = '',
    this.sanPhamYeuCau = '',
    this.noiDung = '',
  });
}

class GeminiAudioService {
  static const int _inlineLimitBytes = 18 * 1024 * 1024; // 18 MB

  /// Tải danh sách model Gemini đang hoạt động trực tiếp từ API Key của người dùng.
  static Future<List<GeminiModelInfo>> fetchAvailableModels(String apiKey) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('Vui lòng nhập Gemini API Key trước khi tải danh sách model.');
    }
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models?key=${Uri.encodeQueryComponent(cleanKey)}',
    );
    final resp = await http.get(uri).timeout(const Duration(seconds: 20));
    if (resp.statusCode >= 400) {
      String detail = resp.body;
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['error'] is Map && err['error']['message'] != null) {
          detail = err['error']['message'].toString();
        }
      } catch (_) {}
      throw Exception('Không tải được danh sách model (${resp.statusCode}): $detail');
    }

    final decoded = jsonDecode(resp.body);
    final catalogMap = {for (final m in kGeminiModelCatalog) m.id: m};
    final out = <GeminiModelInfo>[];
    final seen = <String>{};

    if (decoded is Map && decoded['models'] is List) {
      for (final raw in (decoded['models'] as List)) {
        if (raw is! Map) continue;
        final methods = raw['supportedGenerationMethods'];
        if (methods is List && !methods.contains('generateContent')) continue;

        String name = (raw['name'] ?? '').toString().trim();
        if (name.startsWith('models/')) {
          name = name.substring('models/'.length);
        }
        if (name.isEmpty || !name.toLowerCase().contains('gemini')) continue;
        if (isDeprecatedGeminiModel(name)) continue;
        if (name.toLowerCase().contains('embedding') || name.toLowerCase().contains('tts')) continue;
        if (!seen.add(name)) continue;

        if (catalogMap.containsKey(name)) {
          out.add(catalogMap[name]!);
        } else {
          final low = name.toLowerCase();
          final isPaid = low.contains('pro') || low.contains('carbon') || low.contains('neon') || low.contains('ultra');
          out.add(
            GeminiModelInfo(
              id: name,
              tier: isPaid ? 'Có thể cần trả phí' : 'Miễn phí / Trả phí',
              badge: low.contains('flash') || low.contains('helium') ? 'Nhanh' : 'Khả dụng',
              note: (raw['description'] ?? 'Model khả dụng từ API Key của bạn.').toString(),
              isFreeFriendly: !isPaid,
            ),
          );
        }
      }
    }

    // Ưu tiên đưa các model khuyên dùng trong catalog lên đầu theo đúng thứ tự
    final order = {for (var i = 0; i < kGeminiModelCatalog.length; i++) kGeminiModelCatalog[i].id: i};
    out.sort((a, b) {
      final oa = order[a.id] ?? 999;
      final ob = order[b.id] ?? 999;
      if (oa != ob) return oa.compareTo(ob);
      return a.id.compareTo(b.id);
    });
    return out.isNotEmpty ? out : List<GeminiModelInfo>.from(kGeminiModelCatalog);
  }

  /// Phân tích file ghi âm (.m4a) thành Biên bản cuộc họp hoặc Tóm tắt nhanh bằng Gemini API.
  static Future<AudioAiResult> analyzeAudio({
    required String audioPath,
    required String apiKey,
    required String model,
    required String mode, // 'minutes' | 'summary'
    String topicHint = '',
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('Chưa nhập Gemini API Key. Vui lòng vào tab Cài đặt hoặc nhập trực tiếp bên dưới.');
    }
    final cleanModel = normalizeGeminiModel(model);
    final file = File(audioPath);
    if (!await file.exists()) {
      throw Exception('Không tìm thấy tệp ghi âm trên máy.');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw Exception('Tệp ghi âm trống, vui lòng thử ghi lại.');
    }

    final anchor = todayIso();
    final hintLine = topicHint.trim().isEmpty
        ? ''
        : '\nChủ đề / bối cảnh do người dùng ghi chú: "${topicHint.trim()}".\n';

    final prompt = mode == 'minutes'
        ? '''Bạn là thư ký chuyên nghiệp tại cơ quan nhà nước Việt Nam.
Hãy nghe toàn bộ đoạn ghi âm đính kèm và thực hiện đồng thời 2 việc:
(1) Lập BIÊN BẢN CUỘC HỌP ngắn gọn, mạch lạc bằng tiếng Việt theo cấu trúc rõ ràng:
- Thời gian / Bối cảnh (nếu có)
- Nội dung thảo luận chính (gạch đầu dòng kèm mốc phút:giây nếu nghe rõ)
- Kết luận & Chỉ đạo quan trọng
- Phân công triển khai
(2) Lọc ra danh sách đầu việc / nhiệm vụ cụ thể cần triển khai (nếu có).
Ngày hôm nay là $anchor (dùng để quy đổi các mốc như "ngày mai", "thứ Sáu tuần này", "tuần sau" sang YYYY-MM-DD; nếu không nêu rõ hạn thì để trống).$hintLine
Chỉ trả về JSON hợp lệ theo mẫu sau (không bọc thêm chữ thừa):
{
  "tieu_de": "Tiêu đề ngắn gọn cho biên bản",
  "noi_dung": "Toàn bộ nội dung biên bản trình bày sạch đẹp bằng văn bản thuần (xuống dòng rõ ràng)",
  "nhiem_vu": [
    {
      "ten_nhiem_vu": "Tên đầu việc cụ thể",
      "han_hoan_thanh": "YYYY-MM-DD hoặc chuỗi rỗng",
      "muc_uu_tien": "Khẩn cấp | Cao | Trung bình | Thấp",
      "vai_tro": "Chủ trì | Phối hợp | Theo dõi",
      "ghi_chu": "Ngắn gọn"
    }
  ]
}'''
        : '''Bạn là trợ lý ghi chép thông minh bằng tiếng Việt.
Hãy nghe toàn bộ đoạn ghi âm đính kèm và lập BẢN TÓM TẮT NHANH thật súc tích, dễ đọc:
- Tóm tắt tổng quan (2-3 câu)
- Các ý chính (gạch đầu dòng ngắn gọn)
- Việc cần làm tiếp theo (nếu có)
Ngày hôm nay là $anchor (quy đổi mốc thời gian tương đối sang YYYY-MM-DD nếu có).$hintLine
Chỉ trả về JSON hợp lệ theo mẫu sau (không bọc thêm chữ thừa):
{
  "tieu_de": "Tiêu đề ngắn gọn cho ghi chú",
  "noi_dung": "Nội dung tóm tắt rõ ràng bằng văn bản thuần",
  "nhiem_vu": [
    {
      "ten_nhiem_vu": "Tên việc cần làm (nếu có)",
      "han_hoan_thanh": "YYYY-MM-DD hoặc chuỗi rỗng",
      "muc_uu_tien": "Khẩn cấp | Cao | Trung bình | Thấp",
      "vai_tro": "Chủ trì | Phối hợp | Theo dõi",
      "ghi_chu": ""
    }
  ]
}''';

    Map<String, dynamic> audioPart;
    if (bytes.length <= _inlineLimitBytes) {
      audioPart = {
        'inline_data': {
          'mime_type': 'audio/mp4',
          'data': base64Encode(bytes),
        },
      };
    } else {
      final fileUri = await _uploadToGeminiFiles(bytes, cleanKey);
      audioPart = {
        'file_data': {
          'mime_type': 'audio/mp4',
          'file_uri': fileUri,
        },
      };
    }

    Future<http.Response> sendWithModel(String targetModel) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$targetModel:generateContent?key=${Uri.encodeQueryComponent(cleanKey)}',
      );
      return http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt},
                    audioPart,
                  ],
                }
              ],
              'generationConfig': {
                'temperature': 0.2,
              },
            }),
          )
          .timeout(const Duration(seconds: 120));
    }

    String usedModel = cleanModel;
    http.Response resp = await sendWithModel(usedModel);

    // Tự động dự phòng (Auto-Fallback): nếu model cũ bị 404/ngừng hỗ trợ hoặc 503/429 quá tải,
    // tự gọi API lấy danh sách model đang hoạt động và chạy lại ngay lập tức.
    if (resp.statusCode == 404 || resp.statusCode == 400 || resp.statusCode == 429 || resp.statusCode == 503) {
      final lowBody = resp.body.toLowerCase();
      final shouldFallback = resp.statusCode == 404 ||
          resp.statusCode == 503 ||
          resp.statusCode == 429 ||
          lowBody.contains('not found') ||
          lowBody.contains('deprecated') ||
          lowBody.contains('not supported');
      if (shouldFallback) {
        try {
          final live = await fetchAvailableModels(cleanKey);
          final fallbackModel = pickBestFallbackModel(live, excludeId: usedModel);
          if (fallbackModel != null && fallbackModel.isNotEmpty) {
            usedModel = fallbackModel;
            resp = await sendWithModel(usedModel);
          }
        } catch (_) {}
      }
    }

    if (resp.statusCode >= 400) {
      String detail = resp.body;
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['error'] is Map && err['error']['message'] != null) {
          detail = err['error']['message'].toString();
        }
      } catch (_) {}
      throw Exception('Lỗi Gemini API (${resp.statusCode}): $detail');
    }

    final decoded = jsonDecode(resp.body);
    String rawText = '';
    if (decoded is Map && decoded['candidates'] is List && (decoded['candidates'] as List).isNotEmpty) {
      final cand = decoded['candidates'][0];
      if (cand is Map && cand['content'] is Map && cand['content']['parts'] is List) {
        final parts = cand['content']['parts'] as List;
        rawText = parts
            .whereType<Map>()
            .map((p) => (p['text'] ?? '').toString())
            .join('\n')
            .trim();
      }
    }
    if (rawText.isEmpty) {
      throw Exception('Gemini không trả về nội dung phân tích. Vui lòng thử lại.');
    }

    return _parseResponse(rawText, mode, topicHint, resolvedModel: usedModel);
  }

  static Future<String> _uploadToGeminiFiles(List<int> bytes, String apiKey) async {
    final initUri = Uri.parse(
      'https://generativelanguage.googleapis.com/upload/v1beta/files?key=${Uri.encodeQueryComponent(apiKey)}',
    );
    final initResp = await http
        .post(
          initUri,
          headers: {
            'X-Goog-Upload-Protocol': 'resumable',
            'X-Goog-Upload-Command': 'start',
            'X-Goog-Upload-Header-Content-Length': '${bytes.length}',
            'X-Goog-Upload-Header-Content-Type': 'audio/mp4',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'file': {'display_name': 'qlcv_voice_${DateTime.now().millisecondsSinceEpoch}.m4a'},
          }),
        )
        .timeout(const Duration(seconds: 30));

    final uploadUrl = initResp.headers['x-goog-upload-url'];
    if (initResp.statusCode >= 400 || uploadUrl == null || uploadUrl.isEmpty) {
      throw Exception('Không thể tải tệp ghi âm dung lượng lớn lên Gemini (${initResp.statusCode}).');
    }

    final uploadResp = await http
        .post(
          Uri.parse(uploadUrl),
          headers: {
            'Content-Length': '${bytes.length}',
            'X-Goog-Upload-Offset': '0',
            'X-Goog-Upload-Command': 'upload, finalize',
          },
          body: bytes,
        )
        .timeout(const Duration(seconds: 120));

    if (uploadResp.statusCode >= 400) {
      throw Exception('Lỗi tải tệp ghi âm lên Gemini (${uploadResp.statusCode}).');
    }
    final data = jsonDecode(uploadResp.body);
    final fileUri = (data is Map && data['file'] is Map) ? (data['file']['uri'] ?? '').toString() : '';
    if (fileUri.isEmpty) {
      throw Exception('Không nhận được đường dẫn tệp từ Gemini Files API.');
    }
    return fileUri;
  }

  static String? pickBestFallbackModel(List<GeminiModelInfo> models, {String excludeId = ''}) {
    final ex = excludeId.trim().toLowerCase();
    for (final m in models) {
      if (m.id.toLowerCase() != ex && m.isFreeFriendly) return m.id;
    }
    for (final m in models) {
      if (m.id.toLowerCase() != ex) return m.id;
    }
    return null;
  }

  static AudioAiResult _parseResponse(
    String rawText,
    String mode,
    String topicHint, {
    String resolvedModel = kDefaultGeminiModel,
  }) {
    final fallbackTitle = topicHint.trim().isNotEmpty
        ? topicHint.trim()
        : (mode == 'minutes' ? 'Biên bản họp ${formatDateVn(todayIso())}' : 'Tóm tắt ghi âm ${formatDateVn(todayIso())}');

    String cleaned = rawText.trim();
    if (cleaned.startsWith('```')) {
      final firstNl = cleaned.indexOf('\n');
      if (firstNl != -1) {
        cleaned = cleaned.substring(firstNl + 1);
      }
      if (cleaned.endsWith('```')) {
        cleaned = cleaned.substring(0, cleaned.length - 3).trim();
      }
    }

    final startIdx = cleaned.indexOf('{');
    final endIdx = cleaned.lastIndexOf('}');
    if (startIdx != -1 && endIdx > startIdx) {
      final jsonStr = cleaned.substring(startIdx, endIdx + 1);
      try {
        final obj = jsonDecode(jsonStr);
        if (obj is Map) {
          final title = (obj['tieu_de'] ?? '').toString().trim();
          final body = (obj['noi_dung'] ?? '').toString().trim();
          final tasks = <ExtractedVoiceTask>[];
          if (obj['nhiem_vu'] is List) {
            for (final item in (obj['nhiem_vu'] as List)) {
              if (item is Map) {
                final name = (item['ten_nhiem_vu'] ?? '').toString().trim();
                if (name.isEmpty) continue;
                final prioRaw = (item['muc_uu_tien'] ?? 'Trung bình').toString().trim();
                final roleRaw = (item['vai_tro'] ?? 'Chủ trì').toString().trim();
                tasks.add(
                  ExtractedVoiceTask(
                    tenNhiemVu: name,
                    hanHoanThanh: (item['han_hoan_thanh'] ?? '').toString().trim(),
                    mucUuTien: kPriorities.contains(prioRaw) ? prioRaw : 'Trung bình',
                    vaiTro: kRoles.contains(roleRaw) ? roleRaw : 'Chủ trì',
                    ghiChu: (item['ghi_chu'] ?? '').toString().trim(),
                  ),
                );
              }
            }
          }
          if (body.isNotEmpty) {
            return AudioAiResult(
              suggestedTitle: title.isNotEmpty ? title : fallbackTitle,
              content: body,
              tasks: tasks,
              resolvedModel: resolvedModel,
            );
          }
        }
      } catch (_) {}
    }

    return AudioAiResult(
      suggestedTitle: fallbackTitle,
      content: cleaned,
      tasks: const [],
      resolvedModel: resolvedModel,
    );
  }


  static String _buildSchedulePrompt() {
    final now = DateTime.now();
    final wdNames = ['Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy', 'Chủ Nhật'];
    final wd = wdNames[(now.weekday - 1).clamp(0, 6)];
    final today = todayIso();
    return '''Hôm nay là $wd, ngày $today (giờ Việt Nam).
Hãy phân tích đầu vào (lời nói ghi âm hoặc văn bản lịch công tác) và trích xuất TẤT CẢ các mục lịch họp, công tác, tiếp khách hoặc sự kiện thành mảng JSON thuần túy (KHÔNG viết chữ giải thích ngoài JSON).

Quy tắc:
- Tự tính chính xác ngày YYYY-MM-DD cho cách nói tương đối ("hôm nay", "ngày mai", "thứ Năm tuần này", "tuần sau"...).
- Giờ dạng 24h HH:MM (nếu chỉ nói "sáng" -> "08:00", "chiều" -> "14:00").
- loai chỉ chọn 1 trong 4: "Họp", "Công tác", "Tiếp khách", "Sự kiện".
- nhac_truoc_phut là số nguyên thuộc 0, 5, 15, 30, 60 (mặc định 15).

Định dạng JSON bắt buộc (mảng):
[
  {
    "tieu_de": "Tên cuộc họp hoặc nội dung công tác",
    "loai": "Họp",
    "ngay": "$today",
    "gio_bat_dau": "09:00",
    "gio_ket_thuc": "10:30",
    "dia_diem": "",
    "chu_tri": "",
    "thanh_phan": "",
    "noi_dung_chuan_bi": "",
    "nhac_truoc_phut": 15
  }
]''';
  }

  static List<ScheduleItem> _parseScheduleArray(String rawText) {
    var cleaned = rawText.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceFirst(RegExp(r'^```(?:json)?\s*'), '');
      cleaned = cleaned.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final l = cleaned.indexOf('[');
    final r = cleaned.lastIndexOf(']');
    if (l >= 0 && r > l) {
      cleaned = cleaned.substring(l, r + 1);
    }
    final decoded = jsonDecode(cleaned);
    final list = decoded is List ? decoded : (decoded is Map ? [decoded] : <dynamic>[]);
    final out = <ScheduleItem>[];
    for (final item in list) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final title = (map['tieu_de'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      final loaiRaw = (map['loai'] ?? 'Họp').toString().trim();
      final loai = kScheduleTypes.contains(loaiRaw) ? loaiRaw : 'Họp';
      final leadRaw = int.tryParse('${map['nhac_truoc_phut'] ?? 15}') ?? 15;
      final lead = kScheduleRemindOptions.contains(leadRaw) ? leadRaw : 15;
      out.add(
        ScheduleItem(
          id: generateUuidV4(),
          tieuDe: title,
          loai: loai,
          ngay: (map['ngay'] ?? todayIso()).toString().trim().substring(0, (map['ngay'] ?? todayIso()).toString().trim().length >= 10 ? 10 : (map['ngay'] ?? todayIso()).toString().trim().length),
          gioBatDau: (map['gio_bat_dau'] ?? '08:30').toString().trim(),
          gioKetThuc: (map['gio_ket_thuc'] ?? '').toString().trim(),
          diaDiem: (map['dia_diem'] ?? '').toString().trim(),
          chuTri: (map['chu_tri'] ?? '').toString().trim(),
          thanhPhan: (map['thanh_phan'] ?? '').toString().trim(),
          noiDungChuanBi: (map['noi_dung_chuan_bi'] ?? '').toString().trim(),
          nhacTruocPhut: lead,
          trangThai: 'Sắp diễn ra',
        ),
      );
    }
    return out;
  }

  static Future<List<ScheduleItem>> parseSchedulesFromAudio({
    required String apiKey,
    required String model,
    required String audioFilePath,
    void Function(String newModel)? onModelFallback,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('Chưa nhập Gemini API Key trong mục Cài đặt.');
    }
    final file = File(audioFilePath);
    if (!await file.exists()) {
      throw Exception('Không tìm thấy tệp ghi âm.');
    }
    final bytes = await file.readAsBytes();
    final b64 = base64Encode(bytes);
    final payload = {
      'contents': [
        {
          'parts': [
            {'text': _buildSchedulePrompt()},
            {
              'inline_data': {
                'mime_type': 'audio/mp4',
                'data': b64,
              }
            }
          ]
        }
      ],
      'generationConfig': {'temperature': 0.1},
    };
    final text = await _callGenerateWithFallback(
      apiKey: cleanKey,
      model: model,
      payload: payload,
      onModelFallback: onModelFallback,
    );
    return _parseScheduleArray(text);
  }

  static Future<List<ScheduleItem>> parseSchedulesFromText({
    required String apiKey,
    required String model,
    required String inputText,
    void Function(String newModel)? onModelFallback,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('Chưa nhập Gemini API Key trong mục Cài đặt.');
    }
    final payload = {
      'contents': [
        {
          'parts': [
            {'text': '${_buildSchedulePrompt()}\n\nNội dung lịch cần phân tích:\n$inputText'},
          ]
        }
      ],
      'generationConfig': {'temperature': 0.1},
    };
    final text = await _callGenerateWithFallback(
      apiKey: cleanKey,
      model: model,
      payload: payload,
      onModelFallback: onModelFallback,
    );
    return _parseScheduleArray(text);
  }


  static String _buildTaskVoicePrompt(List<String> existingGroups) {
    final today = todayIso();
    final wd = DateTime.now().weekday;
    const wdNames = ['Thứ 2', 'Thứ 3', 'Thứ 4', 'Thứ 5', 'Thứ 6', 'Thứ 7', 'Chủ nhật'];
    final todayWd = wdNames[(wd - 1).clamp(0, 6)];
    final grpHint = existingGroups.isNotEmpty
        ? 'Danh sách nhóm công việc hiện có của người dùng: ${existingGroups.join(', ')}. Nếu phù hợp hãy chọn đúng tên một nhóm trong danh sách này; nếu người dùng nêu nhóm mới thì ghi theo lời nói; nếu không rõ để "".'
        : 'Nếu người dùng nêu nhóm công việc thì điền vào nhom_cong_viec, nếu không rõ để "".';
    return 'Hôm nay là $todayWd ngày $today.\n'
        'Hãy nghe đoạn ghi âm tiếng Việt mô tả một công việc / nhiệm vụ cần làm và trích xuất CHỈ MỘT JSON Object (không markdown, không giải thích):\n'
        '{\n'
        '  "ten_nhiem_vu": "Tên ngắn gọn, rõ ràng của công việc",\n'
        '  "nhom_cong_viec": "Tên nhóm công việc (nếu có)",\n'
        '  "vai_tro": "Chủ trì | Phối hợp | Theo dõi",\n'
        '  "muc_uu_tien": "Khẩn cấp | Cao | Trung bình | Thấp",\n'
        '  "han_hoan_thanh": "YYYY-MM-DD (tính chính xác theo ngày hôm nay $today, nếu không nhắc hạn để rỗng)",\n'
        '  "gio_han": "HH:MM 24h (nếu có nhắc giờ hạn, ví dụ 16:30, không có để rỗng)",\n'
        '  "don_vi_giao": "Đơn vị / lãnh đạo giao việc (nếu có)",\n'
        '  "san_pham_yeu_cau": "Sản phẩm / báo cáo cần nộp (nếu có)",\n'
        '  "noi_dung": "Chi tiết nội dung công việc cần thực hiện"\n'
        '}\n'
        '$grpHint';
  }

  static Future<VoiceTaskDraft> parseTaskFromAudio({
    required String apiKey,
    required String model,
    required String audioFilePath,
    List<String> existingGroups = const [],
    void Function(String newModel)? onModelFallback,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('Chưa nhập Gemini API Key trong mục Cài đặt.');
    }
    final file = File(audioFilePath);
    if (!await file.exists()) {
      throw Exception('Không tìm thấy tệp ghi âm.');
    }
    final bytes = await file.readAsBytes();
    final b64 = base64Encode(bytes);
    final payload = {
      'contents': [
        {
          'parts': [
            {'text': _buildTaskVoicePrompt(existingGroups)},
            {
              'inline_data': {
                'mime_type': 'audio/mp4',
                'data': b64,
              }
            }
          ]
        }
      ],
      'generationConfig': {'temperature': 0.1},
    };
    final text = await _callGenerateWithFallback(
      apiKey: cleanKey,
      model: model,
      payload: payload,
      onModelFallback: onModelFallback,
    );
    var cleaned = text.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      cleaned = cleaned.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final s = cleaned.indexOf('{');
    final e = cleaned.lastIndexOf('}');
    if (s < 0 || e <= s) {
      throw Exception('AI không trích xuất được thông tin công việc rõ ràng. Hãy thử nói lại.');
    }
    final raw = jsonDecode(cleaned.substring(s, e + 1));
    if (raw is! Map) {
      throw Exception('Dữ liệu AI trả về không đúng định dạng.');
    }
    final m = Map<String, dynamic>.from(raw);
    final title = (m['ten_nhiem_vu'] ?? '').toString().trim();
    if (title.isEmpty) {
      throw Exception('AI chưa nghe rõ tên công việc. Hãy thử nói lại rõ hơn.');
    }
    final rawRole = (m['vai_tro'] ?? 'Chủ trì').toString().trim();
    final role = kRoles.contains(rawRole) ? rawRole : 'Chủ trì';
    final rawPrio = (m['muc_uu_tien'] ?? 'Trung bình').toString().trim();
    final prio = kPriorities.contains(rawPrio) ? rawPrio : 'Trung bình';
    var due = (m['han_hoan_thanh'] ?? '').toString().trim();
    if (due.isNotEmpty && !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(due)) {
      due = '';
    }
    var gio = (m['gio_han'] ?? '').toString().trim();
    if (gio.isNotEmpty && !RegExp(r'^\d{1,2}:\d{2}$').hasMatch(gio)) {
      gio = '';
    } else if (gio.length == 4) {
      gio = '0$gio';
    }
    return VoiceTaskDraft(
      tenNhiemVu: title,
      nhomCongViec: (m['nhom_cong_viec'] ?? '').toString().trim(),
      vaiTro: role,
      mucUuTien: prio,
      hanHoanThanh: due,
      gioHan: gio,
      donViGiao: (m['don_vi_giao'] ?? '').toString().trim(),
      sanPhamYeuCau: (m['san_pham_yeu_cau'] ?? '').toString().trim(),
      noiDung: (m['noi_dung'] ?? '').toString().trim(),
    );
  }

  static Future<String> _callGenerateWithFallback({
    required String apiKey,
    required String model,
    required Map<String, dynamic> payload,
    void Function(String newModel)? onModelFallback,
  }) async {
    var activeModel = normalizeGeminiModel(model);
    final tried = <String>{};
    for (int attempt = 0; attempt < 3; attempt++) {
      tried.add(activeModel);
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$activeModel:generateContent?key=${Uri.encodeQueryComponent(apiKey)}',
      );
      final resp = await http
          .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 90));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final candidates = data['candidates'] as List<dynamic>? ?? [];
        if (candidates.isEmpty) {
          throw Exception('Gemini AI không trả về kết quả.');
        }
        final parts = (candidates.first['content']?['parts'] as List<dynamic>?) ?? [];
        final txt = parts.map((p) => (p['text'] ?? '').toString()).join('\n').trim();
        if (attempt > 0 && onModelFallback != null) {
          onModelFallback(activeModel);
        }
        return txt;
      }
      if (resp.statusCode == 404 || resp.statusCode == 429 || resp.statusCode == 503) {
        String? nextModel;
        try {
          final live = await fetchAvailableModels(apiKey);
          for (final m in live) {
            if (!tried.contains(m.id)) {
              nextModel = m.id;
              break;
            }
          }
        } catch (_) {}
        nextModel ??= kGeminiModelCatalog.map((e) => e.id).firstWhere(
              (id) => !tried.contains(id),
              orElse: () => '',
            );
        if (nextModel.isNotEmpty) {
          activeModel = nextModel;
          continue;
        }
      }
      throw Exception('Lỗi Gemini (${resp.statusCode}): ${resp.body.length > 220 ? resp.body.substring(0, 220) : resp.body}');
    }
    throw Exception('Không tìm được model Gemini khả dụng.');
  }

}

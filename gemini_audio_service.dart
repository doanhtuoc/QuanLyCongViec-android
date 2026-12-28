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
}

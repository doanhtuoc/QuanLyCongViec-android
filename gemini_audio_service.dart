import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'models.dart';

const String kDefaultGeminiModel = 'gemini-2.5-flash';

const List<String> kGeminiModelChoices = [
  'gemini-2.5-flash',
  'gemini-2.5-pro',
  'gemini-2.0-flash',
];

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

  AudioAiResult({
    required this.suggestedTitle,
    required this.content,
    this.tasks = const [],
  });
}

class GeminiAudioService {
  static const int _inlineLimitBytes = 18 * 1024 * 1024; // 18 MB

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
    final cleanModel = model.trim().isEmpty ? kDefaultGeminiModel : model.trim();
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

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$cleanModel:generateContent?key=${Uri.encodeQueryComponent(cleanKey)}',
    );
    final resp = await http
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

    return _parseResponse(rawText, mode, topicHint);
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

  static AudioAiResult _parseResponse(String rawText, String mode, String topicHint) {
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
            );
          }
        }
      } catch (_) {}
    }

    // Fallback: trả về toàn bộ văn bản nếu AI không bọc JSON
    return AudioAiResult(
      suggestedTitle: fallbackTitle,
      content: cleaned,
      tasks: const [],
    );
  }
}

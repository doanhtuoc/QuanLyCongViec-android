import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import '../gemini_audio_service.dart';
import '../models.dart';
import '../supabase_service.dart';

/// Trạm Ghi âm chung: ghi âm 1 lần (lưu offline an toàn trên máy),
/// sau đó người dùng tự chọn chuyển thành:
///   - Nhật ký / Biên bản họp ('journal')
///   - Công việc mới ('task')
///   - Lịch công tác / Họp ('schedule')
class VoiceJournalSheet extends StatefulWidget {
  final SupabaseService service;
  final SavedRecordingItem? initialRecording;
  final String? initialTopic;
  final String initialTarget; // 'journal' | 'task' | 'schedule'

  const VoiceJournalSheet({
    super.key,
    required this.service,
    this.initialRecording,
    this.initialTopic,
    this.initialTarget = 'journal',
  });

  @override
  State<VoiceJournalSheet> createState() => _VoiceJournalSheetState();
}

class _VoiceJournalSheetState extends State<VoiceJournalSheet> {
  final AudioRecorder _recorder = AudioRecorder();
  final TextEditingController _topicCtrl = TextEditingController();
  final TextEditingController _inlineKeyCtrl = TextEditingController();

  // Controllers cho kết quả Nhật ký / Biên bản
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();

  // Controllers cho kết quả Công việc
  final TextEditingController _taskTitleCtrl = TextEditingController();
  final TextEditingController _taskGroupCtrl = TextEditingController();
  final TextEditingController _taskUnitCtrl = TextEditingController();
  final TextEditingController _taskDeadlineCtrl = TextEditingController();
  final TextEditingController _taskTimeCtrl = TextEditingController();
  final TextEditingController _taskProductCtrl = TextEditingController();
  final TextEditingController _taskDescCtrl = TextEditingController();
  String _taskRole = 'Chủ trì';
  String _taskPriority = 'Trung bình';

  bool _isRecording = false;
  bool _isPaused = false;
  bool _isAnalyzing = false;
  bool _isSaving = false;
  bool _createExtractedTasks = true;
  bool _deleteAudioAfterSave = false;
  bool _roomFarFieldMode = true; // true = Phòng họp (Thu xa, AGC), false = Ghi gần (Lọc ồn)

  String _target = 'journal'; // 'journal' | 'task' | 'schedule'
  String _mode = 'minutes'; // 'minutes' | 'summary' (dùng cho 'journal')
  String _noteType = 'Ghi chú họp';

  String? _recordedPath;
  String? _savedRecordingId;
  int _elapsedSeconds = 0;
  int _fileSizeBytes = 0;
  double _ampLevel = 0.0;
  String? _errorMsg;

  Timer? _timer;
  List<ExtractedVoiceTask> _extractedTasks = [];
  bool _hasJournalResult = false;
  bool _hasTaskResult = false;
  List<ScheduleItem> _parsedSchedules = [];
  List<bool> _scheduleSelected = [];

  @override
  void initState() {
    super.initState();
    _target = widget.initialTarget;
    _inlineKeyCtrl.text = widget.service.geminiApiKey;
    final rec = widget.initialRecording;
    if (rec != null) {
      _recordedPath = rec.filePath;
      _savedRecordingId = rec.id;
      _elapsedSeconds = rec.durationSeconds;
      _fileSizeBytes = rec.fileSizeBytes;
      _topicCtrl.text = rec.title;
    } else if (widget.initialTopic != null && widget.initialTopic!.trim().isNotEmpty) {
      _topicCtrl.text = widget.initialTopic!.trim();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose();
    _topicCtrl.dispose();
    _inlineKeyCtrl.dispose();
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    _taskTitleCtrl.dispose();
    _taskGroupCtrl.dispose();
    _taskUnitCtrl.dispose();
    _taskDeadlineCtrl.dispose();
    _taskTimeCtrl.dispose();
    _taskProductCtrl.dispose();
    _taskDescCtrl.dispose();
    super.dispose();
  }

  String _fmtDuration(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _nowDisplay() {
    final n = DateTime.now();
    return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year} '
        '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _startRecording() async {
    setState(() => _errorMsg = null);
    try {
      final permitted = await _recorder.hasPermission();
      if (!permitted) {
        setState(() => _errorMsg = 'Ứng dụng chưa được cấp quyền Micro. Vui lòng cấp quyền ghi âm để tiếp tục.');
        return;
      }

      final appDir = await getApplicationDocumentsDirectory();
      final recDir = Directory('${appDir.path}/recordings');
      if (!await recDir.exists()) {
        await recDir.create(recursive: true);
      }
      final outPath = '${recDir.path}/qlcv_rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: _roomFarFieldMode ? 128000 : 96000,
          sampleRate: 44100,
          numChannels: 1,
          autoGain: true,
          echoCancel: !_roomFarFieldMode,
          noiseSuppress: !_roomFarFieldMode,
          androidConfig: AndroidRecordConfig(
            audioSource: _roomFarFieldMode
                ? AndroidAudioSource.camcorder
                : AndroidAudioSource.voiceRecognition,
          ),
        ),
        path: outPath,
      );

      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
        if (!mounted || !_isRecording || _isPaused) return;
        double level = 0.1;
        try {
          final amp = await _recorder.getAmplitude();
          level = ((amp.current + 60) / 60).clamp(0.05, 1.0);
        } catch (_) {}
        if (mounted) {
          setState(() {
            _elapsedSeconds += 1;
            _ampLevel = level;
          });
        }
      });

      setState(() {
        _isRecording = true;
        _isPaused = false;
        _recordedPath = null;
        _savedRecordingId = null;
        _elapsedSeconds = 0;
        _fileSizeBytes = 0;
        _ampLevel = 0.15;
        _hasJournalResult = false;
        _hasTaskResult = false;
        _extractedTasks = [];
        _parsedSchedules = [];
        _scheduleSelected = [];
      });
    } catch (e) {
      setState(() => _errorMsg = 'Không thể bắt đầu ghi âm: $e');
    }
  }

  Future<void> _togglePause() async {
    if (!_isRecording) return;
    try {
      if (_isPaused) {
        await _recorder.resume();
        setState(() => _isPaused = false);
      } else {
        await _recorder.pause();
        setState(() {
          _isPaused = true;
          _ampLevel = 0.0;
        });
      }
    } catch (e) {
      setState(() => _errorMsg = 'Lỗi tạm dừng/tiếp tục: $e');
    }
  }

  Future<void> _stopRecording() async {
    if (!_isRecording) return;
    _timer?.cancel();
    try {
      final path = await _recorder.stop();
      int size = 0;
      if (path != null && await File(path).exists()) {
        size = await File(path).length();
      }
      String? recId;
      if (path != null && size > 0) {
        recId = generateUuidV4();
        final recTitle = _topicCtrl.text.trim().isNotEmpty
            ? _topicCtrl.text.trim()
            : 'Ghi âm ${_nowDisplay()}';
        await widget.service.addSavedRecording(
          SavedRecordingItem(
            id: recId,
            filePath: path,
            title: recTitle,
            createdAt: _nowDisplay(),
            durationSeconds: _elapsedSeconds,
            fileSizeBytes: size,
            isProcessed: false,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isPaused = false;
        _ampLevel = 0.0;
        _recordedPath = path;
        _savedRecordingId = recId;
        _fileSizeBytes = size;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isPaused = false;
        _errorMsg = 'Lỗi dừng ghi âm: $e';
      });
    }
  }

  Future<String?> _ensureApiKey() async {
    String key = widget.service.geminiApiKey.trim();
    if (key.isEmpty && _inlineKeyCtrl.text.trim().isNotEmpty) {
      key = _inlineKeyCtrl.text.trim();
      await widget.service.saveGeminiSettings(
        apiKey: key,
        model: widget.service.geminiModel,
      );
    }
    if (key.isEmpty) {
      setState(
        () => _errorMsg =
            'Vui lòng nhập Gemini API Key bên dưới (hoặc trong tab Cài đặt). Tệp ghi âm của bạn đã được lưu an toàn trên máy.',
      );
      return null;
    }
    return key;
  }

  Future<void> _analyzeWithAi() async {
    final path = _recordedPath;
    if (path == null || path.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng ghi âm trước khi phân tích.');
      return;
    }
    final key = await _ensureApiKey();
    if (key == null) return;

    setState(() {
      _isAnalyzing = true;
      _errorMsg = null;
    });

    try {
      if (_target == 'journal') {
        final res = await GeminiAudioService.analyzeAudio(
          audioPath: path,
          apiKey: key,
          model: widget.service.geminiModel,
          mode: _mode,
          topicHint: _topicCtrl.text.trim(),
        );
        if (res.resolvedModel.isNotEmpty && res.resolvedModel != widget.service.geminiModel) {
          await widget.service.saveGeminiSettings(apiKey: key, model: res.resolvedModel);
        }
        if (!mounted) return;
        setState(() {
          _titleCtrl.text = res.suggestedTitle;
          _bodyCtrl.text = res.content;
          _noteType = _mode == 'minutes' ? 'Ghi chú họp' : 'Nhật ký ngày';
          _extractedTasks = res.tasks;
          _hasJournalResult = true;
        });
      } else if (_target == 'task') {
        final draft = await GeminiAudioService.parseTaskFromAudio(
          apiKey: key,
          model: widget.service.geminiModel,
          audioFilePath: path,
          existingGroups: widget.service.allGroups,
          onModelFallback: (m) => widget.service.saveGeminiSettings(apiKey: key, model: m),
        );
        if (!mounted) return;
        setState(() {
          _taskTitleCtrl.text = draft.tenNhiemVu;
          _taskGroupCtrl.text = draft.nhomCongViec;
          _taskUnitCtrl.text = draft.donViGiao;
          _taskDeadlineCtrl.text = draft.hanHoanThanh;
          _taskTimeCtrl.text = draft.gioHan;
          _taskProductCtrl.text = draft.sanPhamYeuCau;
          _taskDescCtrl.text = draft.noiDung;
          _taskRole = kRoles.contains(draft.vaiTro) ? draft.vaiTro : 'Chủ trì';
          _taskPriority = kPriorities.contains(draft.mucUuTien) ? draft.mucUuTien : 'Trung bình';
          _hasTaskResult = true;
        });
      } else if (_target == 'schedule') {
        final items = await GeminiAudioService.parseSchedulesFromAudio(
          apiKey: key,
          model: widget.service.geminiModel,
          audioFilePath: path,
          onModelFallback: (m) => widget.service.saveGeminiSettings(apiKey: key, model: m),
        );
        if (!mounted) return;
        if (items.isEmpty) {
          setState(() => _errorMsg = 'AI chưa nhận diện được lịch họp/công tác nào trong bản ghi. Hãy thử nói rõ ngày giờ và nội dung.');
        } else {
          setState(() {
            _parsedSchedules = items;
            _scheduleSelected = List<bool>.filled(items.length, true);
          });
        }
      }
    } catch (e) {
      if (!mounted) return;
      final rawErr = e.toString().replaceFirst('Exception: ', '');
      final isNetErr = rawErr.toLowerCase().contains('socket') ||
          rawErr.toLowerCase().contains('failed host lookup') ||
          rawErr.toLowerCase().contains('timeout') ||
          rawErr.toLowerCase().contains('clientexception');
      setState(() {
        _errorMsg = isNetErr
            ? 'Không có kết nối Internet. Tệp ghi âm đã được lưu an toàn trên máy (mục "Ghi âm đã lưu" trong tab Nhật ký) — khi có mạng bạn chỉ cần mở lại và bấm Phân tích AI.'
            : '$rawErr\n(Tệp ghi âm vẫn được lưu an toàn trên máy để bạn thử lại sau.)';
      });
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  Future<void> _finalizeSavedAudio(String title) async {
    if (_savedRecordingId != null) {
      if (_deleteAudioAfterSave) {
        await widget.service.deleteSavedRecording(_savedRecordingId!);
      } else {
        await widget.service.markRecordingProcessed(_savedRecordingId!, newTitle: title);
      }
    }
  }

  Future<void> _saveToJournal() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng nhập tiêu đề nhật ký.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMsg = null;
    });

    try {
      final note = DailyNoteItem(
        id: generateUuidV4(),
        ngayGhi: todayIso(),
        tieuDe: title,
        loai: _noteType,
        noiDung: body,
        ghim: false,
      );
      await widget.service.upsertNote(note);

      int createdTasks = 0;
      if (_createExtractedTasks) {
        for (final t in _extractedTasks.where((e) => e.selected)) {
          final task = TaskItem(
            id: generateUuidV4(),
            tenNhiemVu: t.tenNhiemVu,
            noiDung: t.ghiChu.isNotEmpty ? '${t.ghiChu}\n(Trích từ: $title)' : 'Trích từ ghi âm: $title',
            vaiTro: t.vaiTro,
            mucUuTien: t.mucUuTien,
            ngayBatDau: todayIso(),
            hanHoanThanh: t.hanHoanThanh,
            trangThai: 'Chưa làm',
            phanTramTienDo: 0,
          );
          await widget.service.upsertTask(task);
          createdTasks += 1;
        }
      }

      await _finalizeSavedAudio(title);
      if (!mounted) return;
      Navigator.pop(
        context,
        createdTasks > 0
            ? 'Đã lưu nhật ký và tạo $createdTasks công việc.'
            : 'Đã lưu vào Sổ Nhật ký & đồng bộ Supabase.',
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMsg = 'Lỗi lưu dữ liệu: $e\n(Tệp ghi âm gốc vẫn được lưu an toàn trên máy.)';
        });
      }
    }
  }

  Future<void> _saveToTask() async {
    final title = _taskTitleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng nhập tên công việc.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMsg = null;
    });

    try {
      final task = TaskItem(
        id: generateUuidV4(),
        tenNhiemVu: title,
        nhomCongViec: _taskGroupCtrl.text.trim(),
        donViGiao: _taskUnitCtrl.text.trim(),
        vaiTro: _taskRole,
        mucUuTien: _taskPriority,
        ngayBatDau: todayIso(),
        hanHoanThanh: _taskDeadlineCtrl.text.trim(),
        gioHan: _taskTimeCtrl.text.trim(),
        sanPhamYeuCau: _taskProductCtrl.text.trim(),
        noiDung: _taskDescCtrl.text.trim(),
        trangThai: 'Chưa làm',
        phanTramTienDo: 0,
      );
      await widget.service.upsertTask(task);
      await _finalizeSavedAudio(title);
      if (!mounted) return;
      Navigator.pop(context, 'Đã tạo công việc "$title" & đồng bộ Supabase.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMsg = 'Lỗi lưu công việc: $e';
        });
      }
    }
  }

  Future<void> _saveToSchedules() async {
    final chosen = <ScheduleItem>[];
    for (int i = 0; i < _parsedSchedules.length; i++) {
      if (i < _scheduleSelected.length && _scheduleSelected[i]) {
        chosen.add(_parsedSchedules[i]);
      }
    }
    if (chosen.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng chọn ít nhất 1 lịch để lưu.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMsg = null;
    });

    try {
      for (final sc in chosen) {
        await widget.service.upsertSchedule(sc);
      }
      await _finalizeSavedAudio(chosen.first.tieuDe);
      if (!mounted) return;
      Navigator.pop(context, 'Đã lưu ${chosen.length} lịch công tác & đồng bộ Supabase.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMsg = 'Lỗi lưu lịch công tác: $e';
        });
      }
    }
  }

  String _analyzeButtonLabel() {
    if (_isAnalyzing) return 'Đang gửi ghi âm lên Gemini AI...';
    switch (_target) {
      case 'task':
        return 'AI bóc tách thành Công việc';
      case 'schedule':
        return 'AI bóc tách thành Lịch công tác / Họp';
      default:
        return _mode == 'minutes' ? 'Chuyển thành Biên bản cuộc họp' : 'Tóm tắt nhanh vào Nhật ký';
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = widget.service.geminiApiKey.trim().isNotEmpty;
    final groups = widget.service.allGroups;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.mic, color: Color(0xFFDC2626)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.initialRecording != null
                          ? 'Xử lý tệp ghi âm đã lưu'
                          : 'Ghi âm chung (AI → Việc / Lịch / Nhật ký)',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _isRecording || _isAnalyzing ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _topicCtrl,
                enabled: !_isAnalyzing,
                decoration: const InputDecoration(
                  labelText: 'Chủ đề ghi âm (không bắt buộc)',
                  hintText: 'VD: Giao ban tuần, Nhắc việc báo cáo, Đặt lịch họp...',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              // Khung điều khiển ghi âm
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _isRecording
                      ? const Color(0xFFFEF2F2)
                      : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _isRecording ? const Color(0xFFFCA5A5) : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      _fmtDuration(_elapsedSeconds),
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                        color: _isRecording ? const Color(0xFFDC2626) : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _isRecording
                          ? (_isPaused
                              ? 'Đang tạm dừng ghi âm...'
                              : (_roomFarFieldMode
                                  ? 'Đang thu xa phòng họp (44.1kHz • Tự khuếch đại)...'
                                  : 'Đang ghi gần lọc ồn (44.1kHz • AGC)...'))
                          : (_recordedPath != null
                              ? 'Đã lưu tệp trên máy • Dung lượng: ${_fmtSize(_fileSizeBytes)}'
                              : 'Ghi âm 1 lần — sau đó chọn chuyển thành Công việc, Lịch hoặc Nhật ký'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    if (_isRecording) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: _isPaused ? 0.0 : _ampLevel,
                          minHeight: 6,
                          color: const Color(0xFFDC2626),
                        ),
                      ),
                    ],
                    if (!_isRecording) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(
                                child: Text('Phòng họp (Thu xa)', style: TextStyle(fontSize: 12)),
                              ),
                              selected: _roomFarFieldMode,
                              onSelected: _isAnalyzing ? null : (_) => setState(() => _roomFarFieldMode = true),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(
                                child: Text('Ghi gần (Lọc ồn)', style: TextStyle(fontSize: 12)),
                              ),
                              selected: !_roomFarFieldMode,
                              onSelected: _isAnalyzing ? null : (_) => setState(() => _roomFarFieldMode = false),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!_isRecording)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                            onPressed: _isAnalyzing ? null : _startRecording,
                            icon: const Icon(Icons.fiber_manual_record),
                            label: Text(_recordedPath == null ? 'Bắt đầu ghi âm' : 'Ghi âm bản mới'),
                          )
                        else ...[
                          OutlinedButton.icon(
                            onPressed: _togglePause,
                            icon: Icon(_isPaused ? Icons.play_arrow : Icons.pause),
                            label: Text(_isPaused ? 'Tiếp tục' : 'Tạm dừng'),
                          ),
                          const SizedBox(width: 10),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1E3A8A)),
                            onPressed: _stopRecording,
                            icon: const Icon(Icons.stop),
                            label: const Text('Dừng & Lưu'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              if (_recordedPath != null && !_isRecording) ...[
                const SizedBox(height: 12),
                const Text(
                  'Chọn đích chuyển đổi từ bản ghi âm:',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(child: Text('Công việc', style: TextStyle(fontSize: 12))),
                        selected: _target == 'task',
                        onSelected: _isAnalyzing ? null : (_) => setState(() => _target = 'task'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(child: Text('Lịch họp', style: TextStyle(fontSize: 12))),
                        selected: _target == 'schedule',
                        onSelected: _isAnalyzing ? null : (_) => setState(() => _target = 'schedule'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(child: Text('Nhật ký', style: TextStyle(fontSize: 12))),
                        selected: _target == 'journal',
                        onSelected: _isAnalyzing ? null : (_) => setState(() => _target = 'journal'),
                      ),
                    ),
                  ],
                ),
                if (_target == 'journal') ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Biên bản cuộc họp', style: TextStyle(fontSize: 12))),
                          selected: _mode == 'minutes',
                          onSelected: _isAnalyzing ? null : (_) => setState(() => _mode = 'minutes'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('Tóm tắt nhanh', style: TextStyle(fontSize: 12))),
                          selected: _mode == 'summary',
                          onSelected: _isAnalyzing ? null : (_) => setState(() => _mode = 'summary'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (!hasKey) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _inlineKeyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Gemini API Key (lưu tự động cho lần sau)',
                      hintText: 'Dán AIza... vào đây',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _isAnalyzing ? null : _analyzeWithAi,
                  icon: _isAnalyzing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.auto_awesome),
                  label: Text(_analyzeButtonLabel()),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: _isAnalyzing
                      ? null
                      : () => Navigator.pop(
                            context,
                            'Đã lưu tệp ghi âm trên máy — mở lại trong mục "Ghi âm đã lưu" (tab Nhật ký) để xử lý sau.',
                          ),
                  icon: const Icon(Icons.save_alt, size: 18),
                  label: const Text('Để sau (đã lưu file trên máy)'),
                ),
              ],

              if (_errorMsg != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _errorMsg!,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
                  ),
                ),
              ],

              // 1. Kết quả Nhật ký / Biên bản
              if (_target == 'journal' && _hasJournalResult) ...[
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 6),
                const Text(
                  'Kết quả Nhật ký / Biên bản (chỉnh sửa trước khi lưu):',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tiêu đề Nhật ký / Biên bản *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: kNoteTypes.contains(_noteType) ? _noteType : 'Ghi chú họp',
                  decoration: const InputDecoration(labelText: 'Phân loại', border: OutlineInputBorder()),
                  items: kNoteTypes.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                  onChanged: (v) => setState(() => _noteType = v ?? 'Ghi chú họp'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _bodyCtrl,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung biên bản / tóm tắt',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                if (_extractedTasks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _createExtractedTasks,
                    onChanged: (v) => setState(() => _createExtractedTasks = v ?? false),
                    title: Text(
                      'Tạo thêm ${_extractedTasks.where((e) => e.selected).length} công việc AI phát hiện được',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (_createExtractedTasks)
                    ..._extractedTasks.map(
                      (t) => CheckboxListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.only(left: 12),
                        value: t.selected,
                        onChanged: (v) => setState(() => t.selected = v ?? false),
                        title: Text(t.tenNhiemVu, style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          '${t.mucUuTien} • ${t.vaiTro}${t.hanHoanThanh.isNotEmpty ? ' • Hạn ${formatDateVn(t.hanHoanThanh)}' : ''}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                ],
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _deleteAudioAfterSave,
                  onChanged: (v) => setState(() => _deleteAudioAfterSave = v ?? false),
                  title: const Text(
                    'Xóa tệp ghi âm gốc sau khi lưu (mặc định giữ lại trên máy)',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _isSaving ? null : _saveToJournal,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.save_outlined),
                  label: const Text('Lưu vào Sổ Nhật ký'),
                ),
              ],

              // 2. Kết quả Công việc
              if (_target == 'task' && _hasTaskResult) ...[
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 6),
                const Text(
                  'Công việc AI bóc tách (chỉnh sửa trước khi lưu):',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _taskTitleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tên công việc *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                if (groups.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: groups.contains(_taskGroupCtrl.text.trim()) ? _taskGroupCtrl.text.trim() : null,
                    decoration: const InputDecoration(
                      labelText: 'Chọn nhanh nhóm công việc',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: groups.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _taskGroupCtrl.text = v);
                    },
                  ),
                if (groups.isNotEmpty) const SizedBox(height: 8),
                TextField(
                  controller: _taskGroupCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nhóm công việc',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _taskRole,
                        decoration: const InputDecoration(
                          labelText: 'Vai trò',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: kRoles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                        onChanged: (v) => setState(() => _taskRole = v ?? 'Chủ trì'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _taskPriority,
                        decoration: const InputDecoration(
                          labelText: 'Ưu tiên',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: kPriorities.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                        onChanged: (v) => setState(() => _taskPriority = v ?? 'Trung bình'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _taskDeadlineCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Hạn (YYYY-MM-DD)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _taskTimeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Giờ (HH:MM)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _taskUnitCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Đơn vị / người giao',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _taskProductCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Sản phẩm yêu cầu',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _taskDescCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Nội dung chi tiết',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _deleteAudioAfterSave,
                  onChanged: (v) => setState(() => _deleteAudioAfterSave = v ?? false),
                  title: const Text(
                    'Xóa tệp ghi âm gốc sau khi lưu (mặc định giữ lại trên máy)',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _isSaving ? null : _saveToTask,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: const Text('Lưu Công việc mới'),
                ),
              ],

              // 3. Kết quả Lịch công tác / Họp
              if (_target == 'schedule' && _parsedSchedules.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 6),
                Text(
                  'Lịch công tác AI phát hiện (${_parsedSchedules.length} mục):',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                ...List.generate(_parsedSchedules.length, (i) {
                  final sc = _parsedSchedules[i];
                  final gio = sc.gioKetThuc.isNotEmpty ? '${sc.gioBatDau}-${sc.gioKetThuc}' : sc.gioBatDau;
                  return CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: i < _scheduleSelected.length ? _scheduleSelected[i] : true,
                    onChanged: (v) => setState(() => _scheduleSelected[i] = v ?? false),
                    title: Text(sc.tieuDe, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      '${formatDateVn(sc.ngay)} • $gio • ${sc.loai}'
                      '${sc.diaDiem.isNotEmpty ? ' • ${sc.diaDiem}' : ''}'
                      '${sc.chuTri.isNotEmpty ? ' • ${sc.chuTri}' : ''}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  );
                }),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _deleteAudioAfterSave,
                  onChanged: (v) => setState(() => _deleteAudioAfterSave = v ?? false),
                  title: const Text(
                    'Xóa tệp ghi âm gốc sau khi lưu (mặc định giữ lại trên máy)',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _isSaving ? null : _saveToSchedules,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.event_available),
                  label: const Text('Lưu vào Lịch công tác'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

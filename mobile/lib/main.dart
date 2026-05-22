import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class AppTone {
  static const background = Color(0xFF090B0D);
  static const surface = Color(0xFF111518);
  static const surfaceSoft = Color(0xFF171C20);
  static const line = Color(0xFF2A3238);
  static const text = Color(0xFFF4F0E8);
  static const muted = Color(0xFF9AA2A8);
  static const accent = Color(0xFFB9E6D3);
  static const accentDim = Color(0xFF6BA990);
}

void main() {
  runApp(const NeuronRagApp());
}

class NeuronRagApp extends StatelessWidget {
  const NeuronRagApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Neuron RAG',
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppTone.accent,
          brightness: Brightness.dark,
        ),
        fontFamily: 'Arial',
        scaffoldBackgroundColor: AppTone.background,
        textTheme: ThemeData.dark().textTheme.apply(
          bodyColor: AppTone.text,
          displayColor: AppTone.text,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.045),
          labelStyle: const TextStyle(color: AppTone.muted),
          hintStyle: const TextStyle(color: AppTone.muted),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppTone.line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppTone.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppTone.accent),
          ),
        ),
      ),
      home: const NeuronChatScreen(),
    );
  }
}

class NeuronChatScreen extends StatefulWidget {
  const NeuronChatScreen({super.key});

  @override
  State<NeuronChatScreen> createState() => _NeuronChatScreenState();
}

class _NeuronChatScreenState extends State<NeuronChatScreen>
    with TickerProviderStateMixin {
  final TextEditingController _questionController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<ChatTurn> _turns = [
    ChatTurn(
      question: 'What can I ask?',
      answer:
          'Ask about the pizza restaurant reviews. Try delivery, gluten-free options, pricing, service, or what customers love most.',
      stages: const [],
      evidence: const [],
      usedOllama: false,
      model: 'local demo',
      totalDocuments: 123,
    ),
  ];

  late final AnimationController _pulseController;
  late final Timer _stageTimer;
  bool _isThinking = false;
  bool _isUploading = false;
  int _activeStage = 0;
  int _documentCount = 123;
  List<ThinkingStage> _liveStages = ThinkingStage.defaultFlow;
  List<int> _activeNodes = const [0, 3, 7];

  String get _apiBase {
    if (kIsWeb) return 'http://127.0.0.1:8000';
    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000';
    }
    return 'http://127.0.0.1:8000';
  }

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
    _stageTimer = Timer.periodic(const Duration(milliseconds: 950), (_) {
      if (!_isThinking || !mounted) return;
      setState(() {
        _activeStage = (_activeStage + 1) % _liveStages.length;
        _activeNodes = _liveStages[_activeStage].activeNodes;
      });
    });
    _refreshHealth();
  }

  @override
  void dispose() {
    _stageTimer.cancel();
    _pulseController.dispose();
    _questionController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final question = _questionController.text.trim();
    if (question.isEmpty || _isThinking) return;

    setState(() {
      _isThinking = true;
      _activeStage = 0;
      _activeNodes = const [0, 2, 4];
      _liveStages = ThinkingStage.defaultFlow;
      _turns.add(ChatTurn.pending(question));
      _questionController.clear();
    });
    _scrollToBottom();

    try {
      final response = await http
          .post(
            Uri.parse('$_apiBase/ask'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'question': question}),
          )
          .timeout(const Duration(seconds: 60));

      if (response.statusCode >= 400) {
        throw Exception('Backend returned ${response.statusCode}');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final result = ChatTurn.fromJson(question, data);
      setState(() {
        _turns[_turns.length - 1] = result;
        _documentCount = result.totalDocuments;
        _liveStages = result.stages.isEmpty
            ? ThinkingStage.defaultFlow
            : result.stages;
        _activeStage = _liveStages.length - 1;
        _activeNodes = _liveStages[_activeStage].activeNodes;
      });
    } catch (error) {
      setState(() {
        _turns[_turns.length - 1] = ChatTurn(
          question: question,
          answer:
              'I could not reach the backend at $_apiBase. Start the FastAPI server, then ask again. Error: $error',
          stages: ThinkingStage.defaultFlow,
          evidence: const [],
          usedOllama: false,
          model: 'offline',
          totalDocuments: _documentCount,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _isThinking = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _refreshHealth() async {
    try {
      final response = await http
          .get(Uri.parse('$_apiBase/health'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode >= 400 || !mounted) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      setState(() {
        _documentCount =
            data['documents'] as int? ??
            data['reviews'] as int? ??
            _documentCount;
      });
    } catch (_) {
      // The chat panel already reports connection problems when the user asks.
    }
  }

  Future<void> _pickAndUploadFile() async {
    if (_isUploading) return;
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'txt', 'md'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null) {
      _showSnack('Could not read that file yet.');
      return;
    }

    setState(() => _isUploading = true);
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$_apiBase/memory/file'),
      );
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: file.name),
      );
      final streamed = await request.send().timeout(
        const Duration(seconds: 60),
      );
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode >= 400) {
        throw Exception('Backend returned ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final added = data['added'] as int? ?? 0;
      final total = data['total_documents'] as int? ?? _documentCount;
      setState(() => _documentCount = total);
      _showSnack('Added $added memories from ${file.name}.');
    } catch (error) {
      _showSnack('Upload failed: $error');
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _addPastedText(String title, String text) async {
    if (text.trim().isEmpty || _isUploading) return;
    setState(() => _isUploading = true);
    try {
      final response = await http
          .post(
            Uri.parse('$_apiBase/memory/text'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'title': title, 'text': text}),
          )
          .timeout(const Duration(seconds: 60));
      if (response.statusCode >= 400) {
        throw Exception('Backend returned ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final added = data['added'] as int? ?? 0;
      final total = data['total_documents'] as int? ?? _documentCount;
      setState(() => _documentCount = total);
      _showSnack('Added $added text memories.');
    } catch (error) {
      _showSnack('Could not add text: $error');
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _showAddTextDialog() async {
    final titleController = TextEditingController(text: 'New memory');
    final textController = TextEditingController();
    final result = await showDialog<({String title, String text})>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: FrostedPanel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Add Knowledge',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleController,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: textController,
                    minLines: 6,
                    maxLines: 10,
                    decoration: const InputDecoration(
                      labelText: 'Paste notes, reviews, product info, or docs',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () => Navigator.pop(context, (
                          title: titleController.text.trim(),
                          text: textController.text.trim(),
                        )),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    titleController.dispose();
    textController.dispose();
    if (result != null) {
      await _addPastedText(
        result.title.isEmpty ? 'Pasted memory' : result.title,
        result.text,
      );
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _pulseController,
              builder: (context, _) => CustomPaint(
                painter: NeuralFieldPainter(
                  pulse: _pulseController.value,
                  activeNodes: _activeNodes,
                  isThinking: _isThinking,
                ),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 820;
                final content = wide
                    ? Row(
                        children: [
                          Expanded(flex: 5, child: _buildChatPanel()),
                          const SizedBox(width: 14),
                          SizedBox(width: 318, child: _buildInsightPanel()),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(child: _buildChatPanel()),
                          const SizedBox(height: 12),
                          SizedBox(height: 224, child: _buildInsightPanel()),
                        ],
                      );

                return Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                  child: Column(
                    children: [
                      _buildHeader(),
                      const SizedBox(height: 16),
                      Expanded(child: content),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return FrostedPanel(
      dense: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppTone.accent.withValues(alpha: 0.08),
                border: Border.all(
                  color: AppTone.accent.withValues(alpha: 0.20),
                ),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.hub_outlined,
                color: AppTone.accent,
                size: 18,
              ),
            ),
            const SizedBox(width: 11),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Neuron RAG',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Ask, retrieve, and watch the memory path.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppTone.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Tooltip(
              message: 'Paste text into memory',
              child: IconButton(
                onPressed: _isUploading ? null : _showAddTextDialog,
                icon: const Icon(Icons.note_add_outlined),
                style: IconButton.styleFrom(
                  foregroundColor: AppTone.text,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
            Tooltip(
              message: 'Upload CSV or text file',
              child: IconButton(
                onPressed: _isUploading ? null : _pickAndUploadFile,
                icon: _isUploading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_file_rounded),
                style: IconButton.styleFrom(
                  backgroundColor: AppTone.accent.withValues(alpha: 0.10),
                  foregroundColor: AppTone.accent,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatPanel() {
    return FrostedPanel(
      child: Column(
        children: [
          Expanded(
            child: ListView.separated(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              itemBuilder: (context, index) => ChatBubble(turn: _turns[index]),
              separatorBuilder: (_, _) => const SizedBox(height: 14),
              itemCount: _turns.length,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _questionController,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _ask(),
                    decoration: InputDecoration(
                      hintText: 'Ask anything in your memory...',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Tooltip(
                  message: 'Send question',
                  child: IconButton.filled(
                    onPressed: _isThinking ? null : _ask,
                    style: IconButton.styleFrom(
                      backgroundColor: AppTone.text,
                      foregroundColor: AppTone.background,
                      disabledBackgroundColor: AppTone.line,
                    ),
                    icon: _isThinking
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.arrow_upward_rounded),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInsightPanel() {
    final stages = _isThinking
        ? _liveStages
        : (_turns.last.stages.isEmpty ? _liveStages : _turns.last.stages);
    final evidence = _turns.last.evidence;

    return FrostedPanel(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _isThinking
                      ? Icons.psychology_alt_outlined
                      : Icons.auto_awesome_outlined,
                  color: AppTone.accent,
                  size: 19,
                ),
                const SizedBox(width: 8),
                Text(
                  _isThinking ? 'Thinking Path' : 'How It Worked',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const Spacer(),
                Text(
                  '$_documentCount memories',
                  style: const TextStyle(fontSize: 12, color: AppTone.muted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _MemoryControlStrip(
              uploading: _isUploading,
              onPaste: _showAddTextDialog,
              onUpload: _pickAndUploadFile,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: [
                  for (var i = 0; i < stages.length; i++)
                    StageTile(
                      stage: stages[i],
                      active:
                          i == _activeStage ||
                          (!_isThinking && i == stages.length - 1),
                    ),
                  if (evidence.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text(
                      'Memory fragments',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    for (final item in evidence.take(3))
                      EvidenceTile(evidence: item),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FrostedPanel extends StatelessWidget {
  const FrostedPanel({super.key, required this.child, this.dense = false});

  final Widget child;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: dense ? 12 : 18,
          sigmaY: dense ? 12 : 18,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: AppTone.surface.withValues(alpha: dense ? 0.72 : 0.62),
            border: Border.all(color: Colors.white.withValues(alpha: 0.075)),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dense ? 0.12 : 0.20),
                blurRadius: dense ? 12 : 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.turn});

  final ChatTurn turn;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppTone.text.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 11,
                ),
                child: Text(
                  turn.question,
                  style: const TextStyle(
                    color: AppTone.background,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppTone.surfaceSoft.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.065),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      turn.answer,
                      style: const TextStyle(height: 1.48, color: AppTone.text),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(
                          turn.usedOllama
                              ? Icons.memory_outlined
                              : Icons.offline_bolt_outlined,
                          size: 16,
                          color: AppTone.muted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            turn.usedOllama
                                ? 'Generated with ${turn.model}'
                                : 'Local fallback active',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTone.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class StageTile extends StatelessWidget {
  const StageTile({super.key, required this.stage, required this.active});

  final ThinkingStage stage;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: active
            ? AppTone.accent.withValues(alpha: 0.095)
            : Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active
              ? AppTone.accent.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            active ? Icons.radio_button_checked : Icons.radio_button_unchecked,
            size: 16,
            color: active ? AppTone.accent : AppTone.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stage.label,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  stage.detail,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: AppTone.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class EvidenceTile extends StatelessWidget {
  const EvidenceTile({super.key, required this.evidence});

  final Evidence evidence;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.055)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  evidence.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${evidence.rating}/5',
                style: const TextStyle(
                  color: AppTone.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            evidence.source,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppTone.accentDim),
          ),
          const SizedBox(height: 4),
          Text(
            evidence.review,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              height: 1.35,
              color: AppTone.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _MemoryControlStrip extends StatelessWidget {
  const _MemoryControlStrip({
    required this.uploading,
    required this.onPaste,
    required this.onUpload,
  });

  final bool uploading;
  final VoidCallback onPaste;
  final VoidCallback onUpload;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: uploading ? null : onPaste,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTone.text,
              side: const BorderSide(color: AppTone.line),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.edit_note_rounded, size: 18),
            label: const Text('Paste'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: uploading ? null : onUpload,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTone.text,
              side: const BorderSide(color: AppTone.line),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const Text('CSV/TXT'),
          ),
        ),
      ],
    );
  }
}

class NeuralFieldPainter extends CustomPainter {
  NeuralFieldPainter({
    required this.pulse,
    required this.activeNodes,
    required this.isThinking,
  });

  final double pulse;
  final List<int> activeNodes;
  final bool isThinking;

  static const List<Offset> nodeSeeds = [
    Offset(.12, .20),
    Offset(.28, .13),
    Offset(.46, .22),
    Offset(.68, .15),
    Offset(.86, .25),
    Offset(.20, .48),
    Offset(.38, .42),
    Offset(.58, .52),
    Offset(.78, .45),
    Offset(.16, .76),
    Offset(.42, .82),
    Offset(.70, .74),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final background = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AppTone.background, Color(0xFF0E1114), Color(0xFF12100F)],
      ).createShader(rect);
    canvas.drawRect(rect, background);

    final nodes = [
      for (var i = 0; i < nodeSeeds.length; i++)
        Offset(
          nodeSeeds[i].dx * size.width + sin((pulse * pi * 2) + i) * 6,
          nodeSeeds[i].dy * size.height + cos((pulse * pi * 2) + i * .6) * 6,
        ),
    ];

    final linePaint = Paint()
      ..strokeWidth = 0.8
      ..color = AppTone.accent.withValues(alpha: 0.085);
    final activeLinePaint = Paint()
      ..strokeWidth = 1.2
      ..color = AppTone.accent.withValues(alpha: isThinking ? 0.42 : 0.20);

    for (var i = 0; i < nodes.length - 1; i++) {
      canvas.drawLine(nodes[i], nodes[(i + 2) % nodes.length], linePaint);
      if (i.isEven) {
        canvas.drawLine(nodes[i], nodes[(i + 5) % nodes.length], linePaint);
      }
    }

    for (var i = 0; i < activeNodes.length - 1; i++) {
      final a = nodes[activeNodes[i] % nodes.length];
      final b = nodes[activeNodes[i + 1] % nodes.length];
      canvas.drawLine(a, b, activeLinePaint);
      final t = (pulse + i * .18) % 1;
      final signal = Offset.lerp(a, b, t)!;
      canvas.drawCircle(
        signal,
        2.4 + (sin(pulse * pi * 2) + 1) * 0.8,
        Paint()..color = AppTone.text.withValues(alpha: 0.64),
      );
    }

    for (var i = 0; i < nodes.length; i++) {
      final active = activeNodes.contains(i);
      final radius = active ? 5.2 + sin(pulse * pi * 2) * 1.2 : 3.2;
      canvas.drawCircle(
        nodes[i],
        radius + 7,
        Paint()
          ..color = (active ? AppTone.accent : AppTone.muted).withValues(
            alpha: active ? 0.08 : 0.035,
          ),
      );
      canvas.drawCircle(
        nodes[i],
        radius,
        Paint()
          ..color = active
              ? AppTone.accent.withValues(alpha: 0.62)
              : AppTone.muted.withValues(alpha: 0.24),
      );
    }
  }

  @override
  bool shouldRepaint(covariant NeuralFieldPainter oldDelegate) {
    return oldDelegate.pulse != pulse ||
        oldDelegate.isThinking != isThinking ||
        !listEquals(oldDelegate.activeNodes, activeNodes);
  }
}

class ChatTurn {
  const ChatTurn({
    required this.question,
    required this.answer,
    required this.stages,
    required this.evidence,
    required this.usedOllama,
    required this.model,
    required this.totalDocuments,
  });

  final String question;
  final String answer;
  final List<ThinkingStage> stages;
  final List<Evidence> evidence;
  final bool usedOllama;
  final String model;
  final int totalDocuments;

  factory ChatTurn.pending(String question) {
    return ChatTurn(
      question: question,
      answer: 'Signals are moving through memory...',
      stages: ThinkingStage.defaultFlow,
      evidence: const [],
      usedOllama: false,
      model: 'pending',
      totalDocuments: 0,
    );
  }

  factory ChatTurn.fromJson(String question, Map<String, dynamic> json) {
    return ChatTurn(
      question: question,
      answer: json['answer'] as String? ?? '',
      stages: [
        for (final item in (json['stages'] as List<dynamic>? ?? []))
          ThinkingStage.fromJson(item as Map<String, dynamic>),
      ],
      evidence: [
        for (final item in (json['evidence'] as List<dynamic>? ?? []))
          Evidence.fromJson(item as Map<String, dynamic>),
      ],
      usedOllama: json['used_ollama'] as bool? ?? false,
      model: json['model'] as String? ?? 'unknown',
      totalDocuments: json['total_documents'] as int? ?? 0,
    );
  }
}

class ThinkingStage {
  const ThinkingStage({
    required this.label,
    required this.detail,
    required this.activeNodes,
  });

  final String label;
  final String detail;
  final List<int> activeNodes;

  static const defaultFlow = [
    ThinkingStage(
      label: 'Question enters the network',
      detail: 'The app reads the question and prepares it for search.',
      activeNodes: [0, 2, 4],
    ),
    ThinkingStage(
      label: 'Memory search',
      detail: 'Stored review memories are compared against the question.',
      activeNodes: [1, 3, 5, 7],
    ),
    ThinkingStage(
      label: 'Relevant memories light up',
      detail: 'The closest fragments become context for the answer.',
      activeNodes: [2, 6, 8, 10],
    ),
    ThinkingStage(
      label: 'Answer generation',
      detail: 'The model turns retrieved context into a readable answer.',
      activeNodes: [0, 5, 9, 11],
    ),
  ];

  factory ThinkingStage.fromJson(Map<String, dynamic> json) {
    return ThinkingStage(
      label: json['label'] as String? ?? '',
      detail: json['detail'] as String? ?? '',
      activeNodes: [
        for (final value in (json['active_nodes'] as List<dynamic>? ?? []))
          if (value is int) value,
      ],
    );
  }
}

class Evidence {
  const Evidence({
    required this.title,
    required this.rating,
    required this.review,
    required this.source,
  });

  final String title;
  final int rating;
  final String review;
  final String source;

  factory Evidence.fromJson(Map<String, dynamic> json) {
    return Evidence(
      title: json['title'] as String? ?? 'Review',
      rating: json['rating'] as int? ?? 0,
      review: json['review'] as String? ?? '',
      source: json['source'] as String? ?? 'memory',
    );
  }
}

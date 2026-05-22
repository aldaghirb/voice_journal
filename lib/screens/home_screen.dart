import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:intl/intl.dart';
import '../models/note_model.dart';
import '../services/storage_service.dart';
import '../services/nlp_service.dart';
import '../services/local_llm_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  final StorageService _storageService = StorageService();
  final stt.SpeechToText _speechToText = stt.SpeechToText();
  
  List<Note> _notes = [];
  List<Note> _filteredNotes = [];
  
  bool _isListening = false;
  bool _speechEnabled = false;
  String _currentWords = '';
  
  final LocalLLMService _llmService = LocalLLMService();
  final Map<String, bool> _summarizingNotes = {};
  
  final TextEditingController _searchController = TextEditingController();

  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _initSpeech();
    _loadNotes();
    
    _pulseController = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
    
    _searchController.addListener(() {
      _filterNotes(_searchController.text);
    });

    _initLLM();
  }

  Future<void> _initLLM() async {
    _llmService.onProgressUpdate = (state, progress) {
      if (mounted) setState(() {});
    };
    await _llmService.init();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _searchController.dispose();
    _llmService.dispose();
    super.dispose();
  }

  void _initSpeech() async {
    _speechEnabled = await _speechToText.initialize(
      onError: (error) => debugPrint('Error: $error'),
      onStatus: (status) => debugPrint('Status: $status'),
    );
    setState(() {});
  }

  Future<void> _loadNotes() async {
    final notes = await _storageService.getNotes();
    setState(() {
      _notes = notes;
      _filteredNotes = notes;
    });
  }

  void _filterNotes(String query) {
    if (query.isEmpty) {
      setState(() {
        _filteredNotes = _notes;
      });
      return;
    }

    final lowerQuery = query.toLowerCase();
    setState(() {
      _filteredNotes = _notes.where((note) {
        final matchesText = note.text.toLowerCase().contains(lowerQuery);
        final matchesTags = note.tags.any((tag) => tag.toLowerCase().contains(lowerQuery));
        final matchesDate = DateFormat('yyyy-MM-dd').format(note.date).contains(lowerQuery);
        return matchesText || matchesTags || matchesDate;
      }).toList();
    });
  }

  void _startListening() async {
    if (!_speechEnabled) {
      _speechEnabled = await _speechToText.initialize(
        onError: (error) {
          debugPrint('Speech Error: ${error.errorMsg}');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Speech error: ${error.errorMsg}'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        },
        onStatus: (status) => debugPrint('Speech Status: $status'),
      );
      setState(() {});
    }

    if (!_speechEnabled) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Microphone permission is required to record voice notes.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    try {
      _pulseController.repeat(reverse: true);
      await _speechToText.listen(
        onResult: _onSpeechResult,
        listenFor: const Duration(minutes: 10),
        pauseFor: const Duration(seconds: 5),
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
        ),
      );
      setState(() {
        _isListening = true;
        _currentWords = '';
      });
    } catch (e) {
      _pulseController.stop();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not start microphone: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _stopListening() async {
    _pulseController.stop();
    await _speechToText.stop();
    setState(() {
      _isListening = false;
    });
    
    if (_currentWords.isNotEmpty) {
      _saveCurrentNote();
    }
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    setState(() {
      _currentWords = result.recognizedWords;
    });
    
    if (result.finalResult) {
      _stopListening();
    }
  }

  void _saveNoteAndProcess(String text) async {
    final tags = NLPService.extractTags(text);
    final isReminder = NLPService.isReminder(text);

    final newNote = Note(
      text: text,
      summary: null,
      date: DateTime.now(),
      tags: tags,
      isReminder: isReminder,
    );

    await _storageService.saveNote(newNote);
    await _loadNotes();
    
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isReminder ? 'Reminder saved!' : 'Note saved!'),
        backgroundColor: Theme.of(context).colorScheme.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _summarizeIndividualNote(Note note) async {
    if (_llmService.state != LLMState.ready) return;

    setState(() {
      _summarizingNotes[note.id] = true;
    });

    try {
      final summary = await _llmService.summarizeText(note.text);
      final updatedNote = note.copyWith(summary: summary);
      await _storageService.updateNote(updatedNote);
      await _loadNotes();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to summarize: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      setState(() {
        _summarizingNotes[note.id] = false;
      });
    }
  }

  void _saveCurrentNote() {
    if (_currentWords.trim().isEmpty) return;
    _saveNoteAndProcess(_currentWords);
    setState(() {
      _currentWords = '';
    });
  }

  void _deleteNote(String id) async {
    await _storageService.deleteNote(id);
    await _loadNotes();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            _buildLLMStatusCard(),
            _buildSearchBar(),
            if (_isListening) _buildActiveRecordingArea(),
            Expanded(
              child: _buildNotesList(),
            ),
          ],
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: _buildActionButtons(),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Voice Journal',
                style: Theme.of(context).textTheme.displayLarge?.copyWith(fontSize: 28),
              ).animate().fadeIn(duration: 500.ms).slideY(begin: -0.2),
              const SizedBox(height: 4),
              Text(
                'Capture your thoughts instantly',
                style: Theme.of(context).textTheme.bodyMedium,
              ).animate().fadeIn(delay: 200.ms),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.auto_awesome, color: Theme.of(context).colorScheme.primary),
          ).animate().scale(delay: 400.ms, duration: 400.ms),
        ],
      ),
    );
  }

  Widget _buildLLMStatusCard() {
    if (_llmService.state == LLMState.ready) return const SizedBox.shrink();

    String title = '';
    String subtitle = '';
    double? progressValue;
    Widget? action;

    Future<void> onDownloadPressed() async {
      _llmService.downloadModel();
    }

    switch (_llmService.state) {
      case LLMState.uninitialized:
      case LLMState.paused:
        title = 'Local LLM Model';
        subtitle = 'Download offline model for summarization';
        action = IconButton(
          icon: const Icon(Icons.download, color: Colors.white),
          onPressed: onDownloadPressed,
        );
        break;
      case LLMState.downloading:
        title = 'Downloading Model...';
        subtitle = '${(_llmService.downloadProgress * 100).toStringAsFixed(1)}%';
        progressValue = _llmService.downloadProgress;
        action = IconButton(
          icon: const Icon(Icons.pause, color: Colors.white),
          onPressed: () => _llmService.pauseDownload(),
        );
        break;
      case LLMState.downloaded:
        title = 'Model Downloaded';
        subtitle = 'Tap to load into memory';
        action = IconButton(
          icon: const Icon(Icons.memory, color: Colors.white),
          onPressed: () => _llmService.loadModel(),
        );
        break;
      case LLMState.loading:
        title = 'Loading Model...';
        subtitle = '${(_llmService.loadProgress * 100).toStringAsFixed(1)}%';
        progressValue = _llmService.loadProgress;
        break;
      case LLMState.error:
      case LLMState.unsupported:
        title = _llmService.state == LLMState.unsupported ? 'Unsupported Platform' : 'Error';
        subtitle = _llmService.errorMessage;
        action = IconButton(
          icon: const Icon(Icons.refresh, color: Colors.white),
          onPressed: _llmService.state == LLMState.unsupported
              ? () => _llmService.init()
              : onDownloadPressed,
        );
        break;
      default:
        break;
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.smart_toy, color: Colors.white70),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                    Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                  ],
                ),
              ),
              ?action,
            ],
          ),
          if (progressValue != null) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: progressValue,
              backgroundColor: Colors.white12,
              color: Theme.of(context).colorScheme.primary,
            ),
          ]
        ],
      ),
    ).animate().fadeIn();
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: 'Search by keyword, #tag, or date...',
          prefixIcon: const Icon(Icons.search, color: Colors.white54),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear, color: Colors.white54),
                  onPressed: () {
                    _searchController.clear();
                  },
                )
              : null,
        ),
      ).animate().fadeIn(delay: 300.ms),
    );
  }

  Widget _buildActiveRecordingArea() {
    return Container(
      margin: const EdgeInsets.all(24),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
      ),
      width: double.infinity,
      child: Column(
        children: [
          const Icon(Icons.mic, color: Colors.white70, size: 32)
              .animate(controller: _pulseController)
              .scale(begin: const Offset(1, 1), end: const Offset(1.2, 1.2), duration: 1.seconds),
          const SizedBox(height: 16),
          Text(
            _currentWords.isEmpty ? 'Listening...' : _currentWords,
            style: const TextStyle(fontSize: 18, color: Colors.white, height: 1.5),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ).animate().fadeIn().slideY(begin: 0.1);
  }

  Widget _buildNotesList() {
    if (_filteredNotes.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.notes, size: 64, color: Colors.white24),
            const SizedBox(height: 16),
            Text(
              _searchController.text.isEmpty
                  ? 'No notes yet. Tap the mic to start.'
                  : 'No matching notes found.',
              style: TextStyle(color: Colors.white54),
            ),
          ],
        ),
      ).animate().fadeIn(delay: 500.ms);
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 100),
      itemCount: _filteredNotes.length,
      itemBuilder: (context, index) {
        final note = _filteredNotes[index];
        return _buildNoteCard(note, index);
      },
    );
  }

  Widget _buildNoteCard(Note note, int index) {
    final dateFormat = DateFormat('MMM dd, yyyy • hh:mm a');
    
    return Dismissible(
      key: Key(note.id),
      background: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.error.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(20),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _deleteNote(note.id),
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  dateFormat.format(note.date),
                  style: TextStyle(fontSize: 12, color: Colors.white38),
                ),
                if (note.isReminder)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.alarm, size: 12, color: Theme.of(context).colorScheme.secondary),
                        const SizedBox(width: 4),
                        Text(
                          'Reminder',
                          style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.secondary, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              note.text,
              style: const TextStyle(fontSize: 16, height: 1.5),
            ),
             if (note.summary != null && note.summary!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.auto_awesome, size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        note.summary!,
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.white.withValues(alpha: 0.9),
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (_llmService.state == LLMState.ready) ...[
              const SizedBox(height: 8),
              if (_summarizingNotes[note.id] == true)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Summarizing offline...',
                        style: TextStyle(fontSize: 13, color: Colors.white70, fontStyle: FontStyle.italic),
                      ),
                    ],
                  ),
                )
              else
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    side: BorderSide(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: Icon(Icons.auto_awesome, size: 14, color: Theme.of(context).colorScheme.primary),
                  label: Text(
                    'Summarize with local AI',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: () => _summarizeIndividualNote(note),
                ),
            ],
            if (note.tags.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: note.tags.map((tag) => _buildTag(tag)).toList(),
              ),
            ],
          ],
        ),
      ).animate().fadeIn(delay: Duration(milliseconds: 50 * index)).slideX(begin: 0.1),
    );
  }

  Widget _buildTag(String tag) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
      ),
      child: Text(
        tag,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }



  void _showManualNoteBottomSheet() {
    final TextEditingController noteInputController = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.2), width: 1.5),
          ),
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Write Note Manually',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          fontSize: 20,
                        ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white60),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: noteInputController,
                maxLines: 5,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Type your journal entry here...',
                  hintStyle: const TextStyle(color: Colors.white30),
                  filled: true,
                  fillColor: Colors.black12,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: Theme.of(context).colorScheme.primary),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 4,
                ),
                icon: const Icon(Icons.check_circle_rounded),
                label: const Text(
                  'Save Journal Entry',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                onPressed: () {
                  final text = noteInputController.text.trim();
                  if (text.isNotEmpty) {
                    Navigator.pop(context);
                    _saveNoteAndProcess(text);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Keyboard fallback button
        GestureDetector(
          onTap: _showManualNoteBottomSheet,
          child: Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
              border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
            ),
            child: Icon(
              Icons.keyboard_alt_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 28,
            ),
          ),
        ),
        const SizedBox(width: 24),
        // Mic Button
        GestureDetector(
          onTap: _speechToText.isNotListening ? _startListening : _stopListening,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: _isListening
                    ? [Theme.of(context).colorScheme.error, Colors.redAccent]
                    : [Theme.of(context).colorScheme.primary, const Color(0xFF8B85FF)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: (_isListening
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.primary)
                      .withValues(alpha: 0.4),
                  blurRadius: 20,
                  spreadRadius: 4,
                ),
              ],
            ),
            child: Icon(
              _isListening ? Icons.stop_rounded : Icons.mic_rounded,
              size: 32,
              color: Colors.white,
            ),
          ).animate(target: _isListening ? 1 : 0).scale(begin: const Offset(1, 1), end: const Offset(1.1, 1.1), duration: 200.ms),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'config.dart';

void main() {
  runApp(const VokaApp());
}

class VokaApp extends StatelessWidget {
  const VokaApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Voka AI',
      theme: ThemeData(
        primarySwatch: Colors.blue,
      ),
      home: const ChatScreen(),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({Key? key}) : super(key: key);

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Map<String, dynamic>> _historyMessages = [];
  int _historyOffset = 0;
  bool _isFetchingHistory = false;
  bool _hasMoreHistory = true;
  final int _historyLimit = 20;
  final ScrollController _scrollController = ScrollController();
  bool _trainingMode = false;
  List<Map<String, String>> _users = [];
  String? _selectedUserId;
  String _backendIp = '172.16.18.177'; // Default, change as needed
  List<Map<String, dynamic>> _personas = [];
  String? _selectedPersonaId;
  final List<Map<String, String>> _messages = [];
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  bool _isSendingText = false;
  final TextEditingController _textController = TextEditingController();
  bool _isLoading = false;
  String? _recordedFilePath;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollUpFetchHistory);
    _fetchUsers();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _fetchConversationHistory({bool append = false}) async {
    if (_isFetchingHistory ||
        _selectedUserId == null ||
        _selectedPersonaId == null ||
        !_hasMoreHistory) return;
    setState(() {
      _isFetchingHistory = true;
    });
    int offset = append ? _historyOffset : 0;
    final uri = Uri.parse(
        'http://$_backendIp:8000/v1/conversation/history?user_id=$_selectedUserId&persona_id=$_selectedPersonaId&limit=$_historyLimit&offset=$offset');
    try {
      final response = await http.get(uri);
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        setState(() {
          final List<Map<String, dynamic>> sortedData =
              List<Map<String, dynamic>>.from(data).reversed.toList();
          if (append) {
            _historyMessages.insertAll(0, sortedData);
            _historyOffset += sortedData.length;
          } else {
            _historyMessages = sortedData;
            _historyOffset = sortedData.length;
          }
          if (sortedData.length < _historyLimit) _hasMoreHistory = false;
        });
        // Scroll to bottom after loading history (latest message)
        if (!append) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scrollController.hasClients) {
              _scrollController
                  .jumpTo(_scrollController.position.maxScrollExtent);
            }
          });
        }
      }
    } catch (e) {
      // Optionally handle error
    } finally {
      setState(() {
        _isFetchingHistory = false;
      });
    }
  }

  void _onScrollUpFetchHistory() {
    if (!_isFetchingHistory && _hasMoreHistory) {
      final position = _scrollController.position;
      // Fetch older messages when user scrolls up near the top (within 5 messages)
      if (position.pixels <= 5 * 60) {
        // 60 is approx. message height
        _fetchConversationHistory(append: true);
      }
    }
  }

  Future<void> _fetchUsers() async {
    try {
      final response =
          await http.get(Uri.parse('http://$_backendIp:8000/v1/users'));
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        setState(() {
          _users = data
              .map<Map<String, String>>((u) => {
                    'id': u['id'] as String,
                    'display_name': u['display_name'] as String,
                  })
              .toList();
          if (_users.isNotEmpty && _selectedUserId == null) {
            _selectedUserId = _users.first['id'];
          }
        });
        await _fetchPersonas();
      }
    } catch (e) {
      // Optionally handle error
    }
  }

  Future<void> _fetchPersonas() async {
    if (_selectedUserId == null && _users.isNotEmpty) {
      _selectedUserId = _users.first['id'];
    }
    String url;
    if (_trainingMode) {
      url = 'http://$_backendIp:8000/v1/user/${_selectedUserId}/personas';
    } else {
      url = 'http://$_backendIp:8000/v1/personas';
    }
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        setState(() {
          _personas = data
              .map<Map<String, dynamic>>((p) => {
                    'id': p['id'] as String,
                    'name': p['name'] as String,
                    'description': p['description'] as String,
                  })
              .toList();
          if (_personas.isNotEmpty && _selectedPersonaId == null) {
            _selectedPersonaId = _personas.first['id'];
          }
        });
      }
    } catch (e) {
      // Optionally handle error
    }
  }

  Future<void> _startRecording() async {
    if (await _audioRecorder.hasPermission()) {
      Directory tempDir = await getTemporaryDirectory();
      String filePath = '${tempDir.path}/voka_recorded.wav';
      await _audioRecorder.start(
        const RecordConfig(encoder: AudioEncoder.wav),
        path: filePath,
      );
      setState(() {
        _isRecording = true;
        _recordedFilePath = filePath;
      });
    }
  }

  Future<void> _stopRecording() async {
    if (_isRecording) {
      await _audioRecorder.stop();
      setState(() {
        _isRecording = false;
      });
      if (_recordedFilePath != null) {
        await _sendAudioToBackend(_recordedFilePath!);
      }
    }
  }

  Future<void> _sendAudioToBackend(String filePath) async {
    setState(() {
      _isLoading = true;
    });
    try {
      var request = http.MultipartRequest(
        'POST',
        Uri.parse('http://$_backendIp:8000/api/voice-assistant/process-input/'),
      );
      request.files.add(await http.MultipartFile.fromPath('audio', filePath));
      request.fields['user_id'] = _selectedUserId ?? '';
      request.fields['training_mode'] = _trainingMode ? 'true' : 'false';
      request.fields['persona_id'] = _selectedPersonaId ?? '';
      var response = await request.send();
      if (response.statusCode == 200) {
        final respStr = await response.stream.bytesToString();
        final respJson = jsonDecode(respStr);
        setState(() {
          if (respJson['transcribed_text'] != null &&
              respJson['transcribed_text'].toString().trim().isNotEmpty) {
            _messages
                .add({'role': 'user', 'content': respJson['transcribed_text']});
          }
          _messages.add(
              {'role': 'assistant', 'content': respJson['response'] ?? ''});
        });
      } else {
        setState(() {
          _messages.add({
            'role': 'assistant',
            'content': 'Error: Unable to process audio.'
          });
        });
      }
    } catch (e) {
      setState(() {
        _messages.add({'role': 'assistant', 'content': 'Error: $e'});
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _sendTextToBackend(String text) async {
    if (text.trim().isEmpty || _isSendingText || _isLoading) return;
    setState(() {
      _isSendingText = true;
      _isLoading = true;
      _messages.add({'role': 'user', 'content': text});
    });
    try {
      var request = http.MultipartRequest(
        'POST',
        Uri.parse('http://$_backendIp:8000/api/voice-assistant/process-input'),
      );
      request.fields['user_id'] = _selectedUserId ?? '';
      request.fields['persona_id'] = _selectedPersonaId ?? '';
      request.fields['training_mode'] = _trainingMode ? 'true' : 'false';
      request.fields['text'] = text;
      var response = await request.send();
      if (response.statusCode == 200) {
        final respStr = await response.stream.bytesToString();
        final respJson = jsonDecode(respStr);
        setState(() {
          _messages.add(
              {'role': 'assistant', 'content': respJson['response'] ?? ''});
        });
      } else {
        setState(() {
          _messages.add({
            'role': 'assistant',
            'content': 'Error: Unable to process text input.'
          });
        });
      }
    } catch (e) {
      setState(() {
        _messages.add({'role': 'assistant', 'content': 'Error: $e'});
      });
    } finally {
      setState(() {
        _isSendingText = false;
        _isLoading = false;
        _textController.clear();
      });
    }
  }

  void _showUserDialog() {
    showDialog(
      context: context,
      builder: (context) {
        String? tempSelectedUserId = _selectedUserId;
        return AlertDialog(
          title: const Text('Select User'),
          content: DropdownButtonFormField<String>(
            value: tempSelectedUserId,
            decoration: InputDecoration(
              labelText: 'User',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
              filled: true,
              fillColor: Colors.blue[50],
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            items: _users.map<DropdownMenuItem<String>>((user) {
              return DropdownMenuItem<String>(
                value: user['id'],
                child: Text(
                  user['display_name'] ?? '',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              );
            }).toList(),
            onChanged: (val) {
              tempSelectedUserId = val;
            },
          ),
          actions: [
            TextButton(
              child: const Text('Cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
            TextButton(
              child: const Text('Save'),
              onPressed: () async {
                setState(() {
                  _selectedUserId = tempSelectedUserId;
                  _messages.clear();
                  _historyMessages.clear();
                  _hasMoreHistory = true;
                  _historyOffset = 0;
                });
                Navigator.of(context).pop();
                await _fetchPersonas();
                await _fetchConversationHistory();
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Voka AI'),
        actions: [
          IconButton(
            icon: const Icon(Icons.person),
            tooltip: 'Select User',
            onPressed: _showUserDialog,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () {
              TextEditingController ipController =
                  TextEditingController(text: _backendIp);
              showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Set Backend IP'),
                  content: TextField(
                    controller: ipController,
                    decoration:
                        const InputDecoration(hintText: 'Enter backend IP'),
                  ),
                  actions: [
                    TextButton(
                      child: const Text('Cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    TextButton(
                      child: const Text('Save'),
                      onPressed: () async {
                        setState(() {
                          _backendIp = ipController.text.trim();
                        });
                        Navigator.of(context).pop();
                        await _fetchUsers();
                      },
                    ),
                  ],
                ),
              );
            },
          ),
          Switch(
            value: _trainingMode,
            onChanged: (val) async {
              setState(() {
                _trainingMode = val;
              });
              await _fetchPersonas();
            },
            activeThumbColor: Colors.green,
            inactiveThumbColor: Colors.grey,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: DropdownButtonFormField<String>(
              value: _selectedPersonaId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Persona',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                filled: true,
                fillColor: Colors.blue[50],
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              items: _personas.map<DropdownMenuItem<String>>((persona) {
                return DropdownMenuItem<String>(
                  value: persona['id'],
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          persona['name'] ?? '',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 15),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          persona['description'] ?? '',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.black54),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (val) {
                setState(() {
                  _selectedPersonaId = val;
                  _messages.clear();
                  _historyMessages.clear();
                  _hasMoreHistory = true;
                  _historyOffset = 0;
                });
                _fetchConversationHistory();
              },
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.symmetric(vertical: 8.0, horizontal: 16.0),
            child: Row(
              children: [
                Icon(_isRecording ? Icons.mic : Icons.mic_none,
                    color: _isRecording ? Colors.red : Colors.grey),
                const SizedBox(width: 8),
                Text(_isRecording ? 'Recording...' : 'Not recording',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              itemCount: _historyMessages.length + _messages.length,
              itemBuilder: (context, index) {
                // Oldest message at top, latest at bottom
                Map<String, dynamic> msg;
                if (index < _historyMessages.length) {
                  msg = _historyMessages[index];
                } else {
                  msg = _messages[index - _historyMessages.length];
                }
                final isUser = msg['role'] == 'user';
                return Container(
                  margin:
                      const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                  child: Row(
                    mainAxisAlignment: isUser
                        ? MainAxisAlignment.end
                        : MainAxisAlignment.start,
                    children: [
                      if (!isUser)
                        CircleAvatar(
                          radius: 16,
                          child: Icon(Icons.smart_toy, size: 18),
                        ),
                      if (!isUser) const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width *
                              (isUser ? 0.7 : 0.6),
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              vertical: 8, horizontal: 10),
                          decoration: BoxDecoration(
                            color: isUser ? Colors.blue[50] : Colors.green[50],
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isUser
                                  ? Colors.blue[200]!
                                  : Colors.green[200]!,
                              width: 1.2,
                            ),
                          ),
                          child: Text(
                            msg['text'] ?? msg['content'] ?? '',
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                      ),
                      if (isUser) const SizedBox(width: 8),
                      if (isUser)
                        CircleAvatar(
                          radius: 16,
                          child: Icon(Icons.person, size: 18),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(8.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(width: 12),
                  Text('Processing...'),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 32.0),
            child: Center(
              child: GestureDetector(
                onTap: _isLoading
                    ? null
                    : _isRecording
                        ? _stopRecording
                        : _startRecording,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: _isRecording ? Colors.red : Colors.blue,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: (_isRecording ? Colors.red : Colors.blue)
                            .withOpacity(0.5),
                        blurRadius: 16,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Center(
                    child: _isRecording
                        ? Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.stop,
                                color: Colors.red, size: 28),
                          )
                        : const Icon(Icons.mic, color: Colors.white, size: 40),
                  ),
                ),
              ),
            ),
          ),
          // Text input at the very bottom
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 12, bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            120, // Adjust this value as needed (e.g., 120 for ~5 lines)
                      ),
                      child: Scrollbar(
                        child: TextField(
                          controller: _textController,
                          enabled: !_isLoading && !_isSendingText,
                          maxLines: null,
                          decoration: InputDecoration(
                            hintText: 'Enter message...',
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16)),
                            filled: true,
                            fillColor: Colors.grey[100],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.send),
                    color: Colors.blue,
                    onPressed: (_isLoading || _isSendingText)
                        ? null
                        : () => _sendTextToBackend(_textController.text),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

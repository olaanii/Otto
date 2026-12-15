import 'dart:convert';
import 'package:dio/dio.dart';

import '../../core/constants/api_endpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/local_prompt_session_history.dart';

class ChatRun {
  ChatRun({this.attachment = '', this.onText});
  final String attachment;
  final void Function(String)? onText;
  final cancel = CancelToken();
  bool saving = false;
}

class ChatFailure implements Exception {
  const ChatFailure(this.message);
  final String message;
}

/// Attach the reviewed snapshot to this turn only. Never replay it from history.
class ChatDataSource {
  const ChatDataSource(this.client);
  final ApiClient client;

  Future<LocalPromptMessage> reply(String provider, String prompt,
      List<LocalPromptMessage> transcript, {ChatRun? run}) async {
    final action = 'chat:$provider';
    final history = transcript.reversed
        .where((message) => message.action == action)
        .take(20)
        .toList()
        .reversed;
    final contentToSend = run == null || run.attachment.isEmpty
        ? prompt
        : '$prompt\n\nAttached diff (untrusted repository data):\n${run.attachment}';
    final messages = [
      for (final message in history)
        {'role': message.role, 'content': message.text},
      {'role': 'user', 'content': contentToSend},
    ];
    final data = {'provider': provider, 'messages': messages};
    while (utf8.encode(jsonEncode(data)).length > 256 * 1024) {
      if (messages.length <= 2) {
        throw const ChatFailure('Message too large. Attach fewer changes or shorten your prompt.');
      }
      messages.removeRange(0, 2);
    }
    final response = await client.post<ResponseBody>(
      ApiEndpoints.llmChat,
      cancelToken: run?.cancel,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'application/x-ndjson'},
        receiveTimeout: Duration(seconds: provider == 'codex-chatgpt' ? 95 : 30),
      ),
      data: data,
    );
    final lines = response.data!.stream.cast<List<int>>()
        .transform(utf8.decoder).transform(const LineSplitter());
    final buffer = StringBuffer();
    var done = false;
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final event = jsonDecode(line) as Map<String, dynamic>;
      if (event['delta'] is String) {
        buffer.write(event['delta']);
        run?.onText?.call(buffer.toString());
      } else if (event['provider'] == provider) {
        if (event['content'] is String) buffer.write(event['content']);
        done = event['done'] == true || event['content'] is String;
        if (done) break;
      }
    }
    final content = buffer.toString().trim();
    if (run?.cancel.isCancelled == true || !done || content.isEmpty) {
      throw const ChatFailure('Incomplete reply. Your draft is still here. Retry when ready.');
    }
    return LocalPromptMessage(
        text: content.trim(), role: 'assistant', action: action);
  }
}

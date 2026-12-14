import '../../core/constants/api_endpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/local_prompt_session_history.dart';

/// Send only conversation turns explicitly addressed to the same provider.
/// Workspace summaries, plan events and file diffs stay out of this request.
class ChatDataSource {
  const ChatDataSource(this.client);
  final ApiClient client;

  Future<LocalPromptMessage> reply(String provider, String prompt,
      List<LocalPromptMessage> transcript) async {
    final action = 'chat:$provider';
    final history = transcript.reversed
        .where((message) => message.action == action)
        .take(20)
        .toList()
        .reversed;
    final response = await client.post<Map<String, dynamic>>(
      ApiEndpoints.llmChat,
      data: {
        'provider': provider,
        'messages': [
          for (final message in history)
            {'role': message.role, 'content': message.text},
          {'role': 'user', 'content': prompt},
        ],
      },
    );
    final content = response.data?['content'];
    if (response.data?['provider'] != provider ||
        content is! String ||
        content.trim().isEmpty) {
      throw const FormatException('Missing provider reply');
    }
    return LocalPromptMessage(
        text: content.trim(), role: 'assistant', action: action);
  }
}

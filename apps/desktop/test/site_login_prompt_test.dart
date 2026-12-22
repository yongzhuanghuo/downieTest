import 'package:downie_test/features/downloads/site_login_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isYouTubeSignedOutError', () {
    test('识别明确的登出/会话失效提示', () {
      for (final message in const [
        'You have been logged out',
        'YouTube account has been terminated',
        'Session has expired, please sign in again',
        'LOGIN_REQUIRED',
        'The cookies are no longer valid',
        'This user is no longer logged in',
      ]) {
        expect(isYouTubeSignedOutError(message), isTrue, reason: message);
      }
    });

    test('普通风控提示不当作登出', () {
      expect(
        isYouTubeSignedOutError(
          "Sign in to confirm you're not a bot. This helps protect our community.",
        ),
        isFalse,
      );
      expect(
        isYouTubeSignedOutError('Requested format is not available'),
        isFalse,
      );
      expect(isYouTubeSignedOutError(''), isFalse);
    });
  });

  group('isParseTimeoutError', () {
    test('识别解析超时提示', () {
      expect(isParseTimeoutError('解析失败: 解析超时（120s）'), isTrue);
      expect(isParseTimeoutError('Read timed out'), isTrue);
      expect(isParseTimeoutError('request timeout'), isTrue);
    });

    test('普通解析错误不当作超时', () {
      expect(isParseTimeoutError('解析失败，请检查链接是否正确'), isFalse);
      expect(isParseTimeoutError('Unsupported URL'), isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/referral_deep_link_service.dart';

void main() {
  final service = ReferralDeepLinkService.instance;

  test('extracts referral code from supported query parameters', () {
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite?ref=abc12345'),
      ),
      'ABC12345',
    );
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite?referralCode=z9y8x7w6'),
      ),
      'Z9Y8X7W6',
    );
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite?ReferralCode=c3d4e5f6'),
      ),
      'C3D4E5F6',
    );
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite?code=q1w2e3r4'),
      ),
      'Q1W2E3R4',
    );
  });

  test('extracts referral code from invite path segment', () {
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite/a1b2c3d4'),
      ),
      'A1B2C3D4',
    );
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/share/invite/m5n6o7p8?foo=bar'),
      ),
      'M5N6O7P8',
    );
  });

  test('ignores malformed or unsupported referral codes', () {
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite?ref=abc-123'),
      ),
      isNull,
    );
    expect(
      service.extractReferralCode(
        Uri.parse('https://lockin.app/invite?ref=abc'),
      ),
      isNull,
    );
    expect(
      service.extractReferralCode(
        Uri.parse(
          'https://lockin.app/invite/too-long-code-012345678901234567890',
        ),
      ),
      isNull,
    );
    expect(
      service.extractReferralCode(Uri.parse('https://lockin.app/invite')),
      isNull,
    );
    expect(
      service.extractReferralCode(Uri.parse('https://lockin.app/home?foo=bar')),
      isNull,
    );
  });

  test('validates referral links against expected HTTPS host allow-list', () {
    const allowedHosts = <String>{'lockin.app', 'www.lockin.app'};

    expect(
      service.validateReferralUri(
        Uri.parse('https://lockin.app/invite?ref=abc12345'),
        allowedHosts: allowedHosts,
      ),
      isNull,
    );

    expect(
      service.validateReferralUri(
        Uri.parse('https://www.lockin.app/invite/a1b2c3d4'),
        allowedHosts: allowedHosts,
      ),
      isNull,
    );

    expect(
      service.validateReferralUri(
        Uri.parse('http://lockin.app/invite?ref=abc12345'),
        allowedHosts: allowedHosts,
      ),
      ReferralDeepLinkInvalidReason.unsupportedScheme,
    );

    expect(
      service.validateReferralUri(
        Uri.parse('https://example.com/invite?ref=abc12345'),
        allowedHosts: allowedHosts,
      ),
      ReferralDeepLinkInvalidReason.unsupportedHost,
    );
  });

  test('flags malformed referral candidates and ignores unrelated links', () {
    expect(
      service.validateReferralUri(
        Uri.parse('https://lockin.app/invite'),
        allowedHosts: const <String>{'lockin.app'},
      ),
      ReferralDeepLinkInvalidReason.malformedOrMissingCode,
    );

    expect(
      service.validateReferralUri(
        Uri.parse('https://lockin.app/home?foo=bar'),
        allowedHosts: const <String>{'lockin.app'},
      ),
      isNull,
    );
  });
}

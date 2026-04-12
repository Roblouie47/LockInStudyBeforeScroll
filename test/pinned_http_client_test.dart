import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/services/pinned_http_client.dart';

void main() {
  const certificateDerBase64 =
      'MIIDCTCCAfGgAwIBAgIUE8P8YKyiG8Ye+9UuCNrRZlcsKDkwDQYJKoZIhvcNAQELBQAwFDESMBAGA1UEAwwJbG9jYWxob3N0MB4XDTI2MDQxMTEwNTk1N1oXDTI2MDQxMjEwNTk1N1owFDESMBAGA1UEAwwJbG9jYWxob3N0MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAwIoCFP73p9Ps2yhcuhlvcX2fk4+qof3Iax1BWky14gzbrnA64peLACwb7UWJFnKqNbWapbwDG1OYiMXP6tjVXlFzOqZ5pw7ySuD1p8Lj36KtUHoXRr+KA66Gg4kfzJUQkyDgpripf/b89VYw0rNDnbRUQlkGXgeXP8BsOikvJ0prin0l/Z7NrqcHrXXN+K0HxZ4nYnfwkm9ZO1NNPUbC6R+5dYtem62w3aVCb9kLoWR0cvtzpSpvbPTxw4ixnv6s3Q51sWkhqVF54fgTlhm2ug4kVJLwGtmo+3/nbWBZdO2n5k65dCLba34yj1egXSRSzOTba9YwrOrnsXFwThcMGQIDAQABo1MwUTAdBgNVHQ4EFgQUtVD0kcR4gVCplJHlos2grYf+vEswHwYDVR0jBBgwFoAUtVD0kcR4gVCplJHlos2grYf+vEswDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAQEAtG7oxYXxwzZKH0HL9e/erUZ8KfEsjJv1TBe119b9U/YnPsopuqak2G5S+T21U1Q3/qHqcpkU6mNAD8Zy7kr4ONErpFRcQhVAV45fVBgJ5JsRKuwZ6ZU9b+uMAtX+fNzW2v+Y25q9+YxXWv1/WN3omig4Br/m3h46951mxsd66P4p6X1GgV3KqPC+LruYCEZxmQlWPBuWMLHlZo0I+DIATZx7ToMEdxM2P3J9ugeOxORgEf8oi1xU5Vr8RjVLQfahdeKb03CKLWGVouQTHDfoKhdxYnaDv9xWTCeiCXgooU6VjYGrNj54h0sWCEfHJgNLnsOOj3bd+1z751k+XhxtTQ==';
  const certificatePin = 'j0BH3XjS7xeRLbeG6uYNEKjL8+d0GEevIBl0DD01cZ0=';
  const spkiPin = 'P+YKvaeTVRFVjeE51p3Sv98m8URjkut+wOj42x+OLTY=';

  Uint8List certificateDer() => base64Decode(certificateDerBase64);

  test('observed pins include both certificate and SPKI hashes', () async {
    final observedPins =
        await PinnedHttpClient.debugObservedPinsForCertificateDer(
          certificateDer(),
        );

    expect(observedPins, contains(certificatePin));
    expect(observedPins, contains(spkiPin));
  });

  test('pin normalization preserves both certificate and SPKI pin formats', () {
    final parsed = PinnedHttpClient.parseSha256Pins(
      'sha256/$certificatePin sha256/$spkiPin',
    );

    expect(parsed, contains(certificatePin));
    expect(parsed, contains(spkiPin));
  });
}

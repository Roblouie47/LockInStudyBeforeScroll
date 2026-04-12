import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

class PinnedTransportException implements IOException {
  const PinnedTransportException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

class PinnedHttpClient extends http.BaseClient {
  PinnedHttpClient({
    required Set<String> allowedHosts,
    required Set<String> sha256Pins,
    this.connectTimeout = const Duration(seconds: 12),
  }) : _allowedHosts = allowedHosts
           .map((host) => host.trim().toLowerCase())
           .where((host) => host.isNotEmpty)
           .toSet(),
       _sha256Pins = sha256Pins
           .map((pin) => pin.trim())
           .where((pin) => pin.isNotEmpty)
           .toSet(),
       _delegate = IOClient(
         _buildHttpClient(
           allowedHosts
               .map((host) => host.trim().toLowerCase())
               .where((host) => host.isNotEmpty)
               .toSet(),
           sha256Pins
               .map((pin) => pin.trim())
               .where((pin) => pin.isNotEmpty)
               .toSet(),
           connectTimeout,
         ),
       ) {
    if (_allowedHosts.isEmpty) {
      throw const PinnedTransportException(
        'missing_pinned_hosts',
        'Sensitive transport hosts are not configured.',
      );
    }
    if (_sha256Pins.isEmpty) {
      throw const PinnedTransportException(
        'missing_tls_pins',
        'Certificate pins are not configured for sensitive transport.',
      );
    }
  }

  final Duration connectTimeout;
  final Set<String> _allowedHosts;
  final Set<String> _sha256Pins;
  final IOClient _delegate;

  static Set<String> parseSha256Pins(String rawPins) {
    final normalized = <String>{};
    for (final token in rawPins.split(RegExp(r'[\s,;]+'))) {
      final pin = _normalizeSha256Pin(token);
      if (pin != null) {
        normalized.add(pin);
      }
    }
    return normalized;
  }

  static HttpClient _buildHttpClient(
    Set<String> allowedHosts,
    Set<String> sha256Pins,
    Duration connectTimeout,
  ) {
    final client = HttpClient();
    client.connectionTimeout = connectTimeout;
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory =
        (Uri url, String? proxyHost, int? proxyPort) async {
          if (url.scheme.toLowerCase() != 'https') {
            throw const PinnedTransportException(
              'https_required',
              'Sensitive requests require HTTPS.',
            );
          }

          final normalizedHost = url.host.trim().toLowerCase();
          if (!allowedHosts.contains(normalizedHost)) {
            throw const PinnedTransportException(
              'unpinned_host',
              'Sensitive request host is not allowlisted for pinning.',
            );
          }

          if (proxyHost != null || proxyPort != null) {
            throw const PinnedTransportException(
              'proxy_not_supported',
              'Sensitive pinned transport does not allow proxy interception.',
            );
          }

          final port = url.hasPort ? url.port : 443;
          final task = await SecureSocket.startConnect(url.host, port);
          final socket = task.socket
              .timeout(
                connectTimeout,
                onTimeout: () {
                  task.cancel();
                  throw const PinnedTransportException(
                    'tls_connect_timeout',
                    'Secure connection timed out.',
                  );
                },
              )
              .then((secureSocket) async {
                final certificate = secureSocket.peerCertificate;
                if (certificate == null) {
                  secureSocket.destroy();
                  throw const PinnedTransportException(
                    'missing_peer_certificate',
                    'Peer certificate is unavailable for pin validation.',
                  );
                }

                final observedPins = await _observedPins(certificate.der);
                if (!observedPins.any(sha256Pins.contains)) {
                  secureSocket.destroy();
                  throw const PinnedTransportException(
                    'tls_pin_mismatch',
                    'Server certificate pin validation failed.',
                  );
                }
                return secureSocket;
              });

          return ConnectionTask.fromSocket<Socket>(socket, task.cancel);
        };
    return client;
  }

  static Future<String> _sha256Pin(Uint8List bytes) async {
    final digest = await Sha256().hash(bytes);
    return base64Encode(digest.bytes);
  }

  static Future<Set<String>> _observedPins(Uint8List certificateDer) async {
    final observedPins = <String>{await _sha256Pin(certificateDer)};
    final subjectPublicKeyInfo = _extractSubjectPublicKeyInfoDer(
      certificateDer,
    );
    if (subjectPublicKeyInfo != null && subjectPublicKeyInfo.isNotEmpty) {
      observedPins.add(await _sha256Pin(subjectPublicKeyInfo));
    }
    return observedPins;
  }

  static Uint8List? _extractSubjectPublicKeyInfoDer(Uint8List certificateDer) {
    final certificate = _readDerObject(certificateDer, 0);
    if (certificate == null ||
        certificate.tag != 0x30 ||
        certificate.end > certificateDer.length) {
      return null;
    }

    final tbsCertificate = _readDerObject(
      certificateDer,
      certificate.contentStart,
    );
    if (tbsCertificate == null ||
        tbsCertificate.tag != 0x30 ||
        tbsCertificate.end > certificate.end) {
      return null;
    }

    var cursor = tbsCertificate.contentStart;
    var field = _readDerObject(certificateDer, cursor);
    if (field == null) {
      return null;
    }

    if (field.tag == 0xa0) {
      cursor = field.end;
    }

    for (var index = 0; index < 5; index++) {
      field = _readDerObject(certificateDer, cursor);
      if (field == null || field.end > tbsCertificate.end) {
        return null;
      }
      cursor = field.end;
    }

    final subjectPublicKeyInfo = _readDerObject(certificateDer, cursor);
    if (subjectPublicKeyInfo == null ||
        subjectPublicKeyInfo.tag != 0x30 ||
        subjectPublicKeyInfo.end > tbsCertificate.end) {
      return null;
    }

    return Uint8List.sublistView(
      certificateDer,
      subjectPublicKeyInfo.start,
      subjectPublicKeyInfo.end,
    );
  }

  static _DerObject? _readDerObject(Uint8List bytes, int offset) {
    if (offset < 0 || offset >= bytes.length) {
      return null;
    }

    final tag = bytes[offset];
    final lengthOffset = offset + 1;
    if (lengthOffset >= bytes.length) {
      return null;
    }

    final firstLengthByte = bytes[lengthOffset];
    var contentLength = 0;
    var lengthBytes = 1;
    if ((firstLengthByte & 0x80) == 0) {
      contentLength = firstLengthByte;
    } else {
      final additionalLengthBytes = firstLengthByte & 0x7f;
      if (additionalLengthBytes <= 0 || additionalLengthBytes > 4) {
        return null;
      }
      if (lengthOffset + additionalLengthBytes >= bytes.length) {
        return null;
      }
      lengthBytes += additionalLengthBytes;
      for (var index = 0; index < additionalLengthBytes; index++) {
        contentLength = (contentLength << 8) | bytes[lengthOffset + 1 + index];
      }
    }

    final contentStart = offset + 1 + lengthBytes;
    final end = contentStart + contentLength;
    if (contentStart < 0 || end > bytes.length || end < contentStart) {
      return null;
    }

    return _DerObject(
      tag: tag,
      start: offset,
      contentStart: contentStart,
      end: end,
    );
  }

  static String? _normalizeSha256Pin(String raw) {
    var token = raw.trim();
    if (token.isEmpty) {
      return null;
    }

    token = token.replaceAll('"', '').replaceAll("'", '');
    if (token.toLowerCase().startsWith('sha256/')) {
      token = token.substring('sha256/'.length).trim();
    }

    final compactHex = token.replaceAll(':', '').toLowerCase();
    if (RegExp(r'^[0-9a-f]{64}$').hasMatch(compactHex)) {
      return _hexToBase64(compactHex);
    }

    try {
      final decoded = base64Decode(token);
      if (decoded.length != 32) {
        return null;
      }
      return base64Encode(decoded);
    } catch (_) {
      return null;
    }
  }

  static String _hexToBase64(String hex) {
    final bytes = <int>[];
    for (var i = 0; i < hex.length; i += 2) {
      bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return base64Encode(bytes);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final uri = request.url;
    if (uri.scheme.toLowerCase() != 'https') {
      throw const PinnedTransportException(
        'https_required',
        'Sensitive requests require HTTPS.',
      );
    }
    final normalizedHost = uri.host.trim().toLowerCase();
    if (!_allowedHosts.contains(normalizedHost)) {
      throw const PinnedTransportException(
        'unpinned_host',
        'Sensitive request host is not allowlisted for pinning.',
      );
    }
    return _delegate.send(request);
  }

  @override
  void close() {
    _delegate.close();
  }

  @visibleForTesting
  static Future<Set<String>> debugObservedPinsForCertificateDer(
    Uint8List certificateDer,
  ) {
    return _observedPins(certificateDer);
  }
}

class _DerObject {
  const _DerObject({
    required this.tag,
    required this.start,
    required this.contentStart,
    required this.end,
  });

  final int tag;
  final int start;
  final int contentStart;
  final int end;
}

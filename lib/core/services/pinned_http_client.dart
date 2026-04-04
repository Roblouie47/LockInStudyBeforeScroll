import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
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
  }) : _allowedHosts =
           allowedHosts
               .map((host) => host.trim().toLowerCase())
               .where((host) => host.isNotEmpty)
               .toSet(),
       _sha256Pins =
           sha256Pins
               .map((pin) => pin.trim())
               .where((pin) => pin.isNotEmpty)
               .toSet(),
       _delegate = IOClient(_buildHttpClient(
         allowedHosts
             .map((host) => host.trim().toLowerCase())
             .where((host) => host.isNotEmpty)
             .toSet(),
         sha256Pins
             .map((pin) => pin.trim())
             .where((pin) => pin.isNotEmpty)
             .toSet(),
         connectTimeout,
       )) {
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
    client.connectionFactory = (
      Uri url,
      String? proxyHost,
      int? proxyPort,
    ) async {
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

            final observedPin = await _sha256Pin(certificate.der);
            if (!sha256Pins.contains(observedPin)) {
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
}
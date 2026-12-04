import 'dart:async';
import 'dart:io';

class _Room {
  _Room(this.host);
  final WebSocket host;
  final guests = <WebSocket>{};
}

/// Relay only forwards host messages. Put TLS termination in front of it.
class ListenTogetherRelay {
  ListenTogetherRelay._(this._server) {
    _server.listen((request) {
      unawaited(_accept(request).catchError((Object _) {}));
    });
  }
  final HttpServer _server;
  final _rooms = <String, _Room>{};
  int get port => _server.port;

  static Future<ListenTogetherRelay> start({InternetAddress? address, int port = 0}) async =>
      ListenTogetherRelay._(await HttpServer.bind(address ?? InternetAddress.loopbackIPv4, port));

  Future<void> _accept(HttpRequest request) async {
    final parts = request.uri.pathSegments;
    final validToken = RegExp(r'^[a-f0-9]{48}$');
    if (!WebSocketTransformer.isUpgradeRequest(request) || parts.length != 3 ||
        parts[0] != 'room' || !validToken.hasMatch(parts[1]) ||
        (parts[2] != 'host' && parts[2] != 'guest')) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    final token = parts[1];
    final hosting = parts[2] == 'host';
    if ((hosting && (_rooms.containsKey(token) || _rooms.length >= 100)) ||
        (!hosting && (_rooms[token] == null || _rooms[token]!.guests.length >= 20))) {
      request.response.statusCode = HttpStatus.conflict;
      await request.response.close();
      return;
    }
    if (hosting) {
      final socket = await WebSocketTransformer.upgrade(request);
      if (_rooms.containsKey(token) || _rooms.length >= 100) {
        await socket.close(WebSocketStatus.policyViolation);
        return;
      }
      final room = _Room(socket);
      _rooms[token] = room;
      void closeRoom() {
        if (!identical(_rooms[token], room)) return;
        _rooms.remove(token);
        for (final guest in room.guests.toList()) {
          unawaited(guest.close(WebSocketStatus.goingAway));
        }
      }
      socket.listen((message) {
        if (message is! String || message.length > 16384) {
          unawaited(socket.close(WebSocketStatus.messageTooBig));
          return;
        }
        for (final guest in room.guests.toList()) {
          if (guest.readyState == WebSocket.open) guest.add(message);
        }
      }, onDone: closeRoom, onError: (_) => closeRoom(), cancelOnError: true);
    } else {
      final room = _rooms[token]!;
      final socket = await WebSocketTransformer.upgrade(request);
      if (!identical(_rooms[token], room) || room.guests.length >= 20) {
        await socket.close(WebSocketStatus.goingAway);
        return;
      }
      room.guests.add(socket);
      socket.listen((_) => unawaited(socket.close(WebSocketStatus.policyViolation)),
          onDone: () => room.guests.remove(socket),
          onError: (_) => room.guests.remove(socket), cancelOnError: true);
    }
  }

  Future<void> close() async {
    for (final room in _rooms.values.toList()) {
      await room.host.close();
      for (final guest in room.guests.toList()) {
        await guest.close();
      }
    }
    _rooms.clear();
    await _server.close(force: true);
  }
}

({InternetAddress address, int port}) relayListenConfiguration(List<String> args, Map<String, String> environment) {
  final port = int.parse(args.isEmpty ? (environment['PORT'] ?? '8080') : args.first);
  if (port < 0 || port > 65535) throw RangeError.range(port, 0, 65535, 'port');
  final address = InternetAddress(environment['RELAY_BIND'] ?? '127.0.0.1');
  return (address: address, port: port);
}

Future<void> main(List<String> args) async {
  final (:address, :port) = relayListenConfiguration(args, Platform.environment);
  final relay = await ListenTogetherRelay.start(address: address, port: port);
  stdout.writeln('Relay mendengarkan ${address.address}:${relay.port}; gunakan reverse proxy TLS.');
}


import 'dart:io';

abstract interface class FilesConnection {
  bool get filesAvailable;
  Future<WebSocket> openFiles(String operation, {String? fileId});
}

class Transfer {
  const Transfer({
    required this.id,
    required this.host,
    required this.name,
    required this.outgoing,
    required this.size,
    this.offset = 0,
    this.status = 'queued',
    this.uri,
    this.error,
    required this.updated,
  });

  final String id, host, name, status;
  final bool outgoing;
  final int size, offset, updated;
  final String? uri, error;

  Transfer change({
    int? size,
    int? offset,
    String? status,
    String? name,
    String? error,
  }) => Transfer(
    id: id,
    host: host,
    name: name ?? this.name,
    outgoing: outgoing,
    uri: uri,
    size: size ?? this.size,
    offset: offset ?? this.offset,
    status: status ?? this.status,
    updated: DateTime.now().millisecondsSinceEpoch,
    error: error,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'host': host,
    'name': name,
    'outgoing': outgoing,
    'size': size,
    'offset': offset,
    'status': status,
    'uri': uri,
    'error': error,
    'updated': updated,
  };

  factory Transfer.fromJson(Map<String, Object?> json) => Transfer(
    id: json['id'] as String,
    host: json['host'] as String,
    name: json['name'] as String,
    outgoing: json['outgoing'] as bool,
    size: json['size'] as int,
    offset: json['offset'] as int,
    status: json['status'] as String,
    uri: json['uri'] as String?,
    error: json['error'] as String?,
    updated: json['updated'] as int,
  );
}

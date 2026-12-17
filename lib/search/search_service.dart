import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../data/index_database.dart';
import 'search_index.dart';
import 'search_query.dart';

/// Runs [SearchIndex] in its own isolate with its own database connection, so
/// that a search never drops a frame.
class SearchService {
  SearchService._(this._isolate, this._commands, this._replies) {
    _replies.listen((message) {
      final (int id, Object? result, String? error) = message as (int, Object?, String?);
      final completer = _pending.remove(id)!;
      error == null ? completer.complete(result) : completer.completeError(StateError(error));
    });
  }

  static Future<SearchService> start(String databasePath, String key) async {
    final ready = ReceivePort();
    final replies = ReceivePort();
    final isolate = await Isolate.spawn(
      _serve,
      (ready.sendPort, replies.sendPort, databasePath, key),
      errorsAreFatal: false,
      debugName: 'search',
    );
    final first = await ready.first;
    if (first is! SendPort) {
      replies.close();
      throw StateError(first.toString());
    }
    return SearchService._(isolate, first, replies);
  }

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _replies;
  final _pending = <int, Completer<Object?>>{};
  var _nextId = 0;

  Future<T> _call<T>(T Function(SearchIndex) body) async {
    final id = _nextId++;
    final completer = _pending[id] = Completer<Object?>();
    _commands.send((id, body));
    return await completer.future as T;
  }

  // Static helpers keep the closures sent to the isolate free of `this`.
  static SearchResults Function(SearchIndex) _searchJob(
    SearchQuery query,
    Float32List? embedding,
  ) =>
      (index) => index.search(query, embedding);

  static SearchResults Function(SearchIndex) _similarJob(
    Float32List embedding,
    String? exclude,
  ) =>
      (index) => index.similar(embedding, exclude: exclude);

  static int _warmUp(SearchIndex index) => index.length;

  /// Loads the index ahead of the first search.
  Future<void> warmUp() => _call(_warmUp);

  Future<SearchResults> search(SearchQuery query, Float32List? embedding) =>
      _call(_searchJob(query, embedding));

  Future<SearchResults> similar(Float32List embedding, {String? exclude}) =>
      _call(_similarJob(embedding, exclude));

  Future<void> close() async {
    final closed = ReceivePort();
    _isolate.addOnExitListener(closed.sendPort);
    _commands.send(null);
    await closed.first;
    closed.close();
    _replies.close();
    for (final completer in _pending.values) {
      completer.completeError(StateError('The search service was closed'));
    }
    _pending.clear();
  }

  static void _serve((SendPort, SendPort, String, String) setup) {
    final (ready, replies, path, key) = setup;
    final IndexDatabase database;
    try {
      database = IndexDatabase.open(path, key);
    } catch (e) {
      ready.send(e.toString());
      return;
    }
    final index = SearchIndex(database);
    final commands = ReceivePort();
    ready.send(commands.sendPort);
    commands.listen((message) {
      if (message == null) {
        database.close();
        commands.close();
        return;
      }
      final (int id, Object? Function(SearchIndex) body) =
          message as (int, Object? Function(SearchIndex));
      try {
        index.refresh();
        replies.send((id, body(index), null));
      } catch (e) {
        replies.send((id, null, e.toString()));
      }
    });
  }
}

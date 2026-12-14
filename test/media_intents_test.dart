import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris/main.dart' show listenForMediaIntents;
import 'package:iris/models/file.dart';

void main() {
  test(
    'only skip startup replay; late documents cannot replace a newer intent',
    () async {
      final events = StreamController<String>(sync: true);
      final slow = Completer<FileItem>();
      final opened = <String>[];
      FileItem file(String uri) =>
          FileItem(name: uri, uri: uri, type: ContentType.audio);
      final stop = listenForMediaIntents(
        events.stream,
        initialUri: 'A',
        resolve: (uri) async => uri == 'slow' ? await slow.future : file(uri),
        open: (file) async => opened.add(file.uri),
      );
      events.add('A');
      await Future<void>.delayed(Duration.zero);
      events.add('slow');
      events.add('B');
      await Future<void>.delayed(Duration.zero);
      events.add('A');
      await Future<void>.delayed(Duration.zero);
      slow.complete(file('slow'));
      await Future<void>.delayed(Duration.zero);
      events.add('C');
      stop();
      await events.close();
      expect(opened, ['B', 'A']);
    },
  );
}

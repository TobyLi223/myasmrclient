import 'package:asmr_client/domain/source_work.dart';
import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/features/work/track_tree_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('indexes deep folders and computes descendant summaries once', () {
    const source = SourceWork(
      sourceKey: 'eara',
      sourceId: 'deep',
      rj: 'RJ000001',
      title: 'Deep tree',
      tracks: [
        TrackNode(
          trackKey: 'root',
          parentKey: null,
          title: 'Root',
          type: 'folder',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'level-1',
          parentKey: 'root',
          title: 'Level 1',
          type: 'folder',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'level-2',
          parentKey: 'level-1',
          title: 'Level 2',
          type: 'folder',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'level-3',
          parentKey: 'level-2',
          title: 'Level 3',
          type: 'folder',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'level-4',
          parentKey: 'level-3',
          title: 'Level 4',
          type: 'folder',
          sortOrder: 0,
        ),
        TrackNode(
          trackKey: 'voice',
          parentKey: 'level-4',
          title: 'voice.mp3',
          type: 'audio',
          fileSizeBytes: 1024,
          sortOrder: 0,
        ),
      ],
    );

    final model = TrackTreeModel.fromSourceWork(source);

    expect(model.childrenOf(null).single.trackKey, 'root');
    expect(model.childrenOf('level-3').single.trackKey, 'level-4');
    expect(model.summaryOf('root').audio, 1);
    expect(model.summaryOf('root').bytes, 1024);
    expect(model.displayTitle(source.tracks.last), 'voice.mp3');
  });

  test('uses a readable fallback for untitled nodes', () {
    const track = TrackNode(
      trackKey: 'untitled',
      parentKey: null,
      title: '',
      type: 'audio',
      sortOrder: 0,
    );

    final model = TrackTreeModel.fromSourceWork(
      const SourceWork(
        sourceKey: 'eara',
        sourceId: 'fallback',
        rj: 'RJ000002',
        title: 'Fallback',
        tracks: [track],
      ),
    );

    expect(model.displayTitle(track), 'audio');
  });
}

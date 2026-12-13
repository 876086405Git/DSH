import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  test('the 0.3 board retains enabled and the stable owner id', () {
    final dynamic board = TeamSnapshot.fromJson({
      'enabled': true,
      'tasks': [
        {
          'id': 'task-2',
          'revision': 3,
          'subject': 'Review',
          'status': 'pending',
          'ownerId': 'child-session',
          'ownerName': 'lead/reviewer',
          'blockedBy': ['task-1'],
          'ready': false,
        },
      ],
    });
    // Dynamic access keeps this regression executable against the older DTO.
    expect(board.enabled, isTrue);
    expect(board.tasks.single.ownerId, 'child-session');
    expect(board.tasks.single.blockedBy, ['task-1']);
    expect(board.tasks.single.ready, isFalse);
    expect(board.members, isEmpty);
  });
}

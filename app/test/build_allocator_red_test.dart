import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pid/src/build_repository.dart';

void main() {
  late Directory repository;
  late File counter;

  setUp(() {
    repository = Directory.systemTemp.createTempSync('pid-build-counter-');
    counter = File('${repository.path}/.pid-build-number');
  });

  tearDown(() {
    repository.deleteSync(recursive: true);
  });

  BuildNumberAllocator allocator() => BuildNumberAllocator(
    repositoryRoot: repository,
    counterFile: counter,
    clock: () => DateTime(2026, 12, 20, 6, 45, 32),
  );

  group('BUILD-ALLOCATOR-RED persistence', () {
    test('BUILD-ALLOCATOR-RED-01 empty counter allocates one', () async {
      final BuildAllocation allocation = await allocator().allocate();

      expect(allocation.identity.numberText, '000001');
      expect(allocation.identity.timestampText, '12/20/26 06:45:32');
      expect(await counter.readAsString(), '1');
    });

    test('BUILD-ALLOCATOR-RED-02 subsequent allocation increments', () async {
      final BuildNumberAllocator shared = allocator();

      await shared.allocate();
      final BuildAllocation second = await shared.allocate();

      expect(second.identity.numberText, '000002');
      expect(await counter.readAsString(), '2');
    });

    test(
      'BUILD-ALLOCATOR-RED-03 allocation is persisted before return',
      () async {
        final BuildAllocation allocation = await allocator().allocate();

        final BuildNumberAllocator reopened = BuildNumberAllocator(
          repositoryRoot: repository,
          counterFile: counter,
          clock: () => DateTime(2026, 12, 20, 7, 0, 0),
        );
        final BuildAllocation next = await reopened.allocate();

        expect(allocation.identity.number, 1);
        expect(next.identity.number, 2);
      },
    );

    test(
      'BUILD-ALLOCATOR-RED-04 persistence failure prevents allocation',
      () async {
        Directory(counter.path).createSync();

        await expectLater(
          allocator().allocate(),
          throwsA(isA<BuildAllocationError>()),
        );
      },
    );
  });

  group('BUILD-ALLOCATOR-RED shared sequence', () {
    test(
      'BUILD-ALLOCATOR-RED-05 development and release share one counter',
      () async {
        final BuildNumberAllocator shared = allocator();

        final BuildAllocation development = await shared.allocate(
          mode: BuildMode.development,
        );
        final BuildAllocation release = await shared.allocate(
          mode: BuildMode.release,
        );

        expect(development.identity.number, 1);
        expect(release.identity.number, 2);
      },
    );

    test(
      'BUILD-ALLOCATOR-RED-06 Windows and Linux share one counter',
      () async {
        final BuildNumberAllocator shared = allocator();

        final BuildAllocation windows = await shared.allocate(
          target: BuildTarget.windows,
        );
        final BuildAllocation linux = await shared.allocate(
          target: BuildTarget.linux,
        );

        expect(windows.identity.number, 1);
        expect(linux.identity.number, 2);
      },
    );

    test('BUILD-ALLOCATOR-RED-07 concurrent allocations are unique', () async {
      const int allocationCount = 24;
      final List<BuildAllocation> allocations = await Future.wait(
        List<Future<BuildAllocation>>.generate(
          allocationCount,
          (int index) => BuildNumberAllocator(
            repositoryRoot: repository,
            counterFile: counter,
            clock: () => DateTime(2026, 12, 20, 6, 45, index),
          ).allocate(),
        ),
      );

      expect(
        allocations.map((BuildAllocation allocation) {
          return allocation.identity.number;
        }).toSet(),
        hasLength(allocationCount),
      );
      expect(
        allocations
            .map((BuildAllocation allocation) => allocation.identity.number)
            .toList()
          ..sort(),
        List<int>.generate(allocationCount, (int index) => index + 1),
      );
      expect(await counter.readAsString(), '$allocationCount');
    });
  });
}

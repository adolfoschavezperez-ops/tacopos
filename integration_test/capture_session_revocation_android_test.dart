import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';
import 'package:tacopos/core/constants/app_constants.dart';
import 'package:tacopos/core/orders/local_order_capture.dart';
import 'package:tacopos/firebase_options.dart';
import 'package:tacopos/models/branch.dart';
import 'package:tacopos/models/employee.dart';
import 'package:tacopos/services/app_session.dart';
import 'package:tacopos/services/local_order_capture_store.dart';
import 'package:tacopos/services/local_order_capture_submitter.dart';
import 'package:tacopos/services/taco_pos_repository.dart';

const _projectId = String.fromEnvironment(
  'TACOPOS_EMULATOR_PROJECT_ID',
  defaultValue: 'demo-distributed-order-capture',
);
const _emulatorHost = String.fromEnvironment(
  'TACOPOS_EMULATOR_HOST',
  defaultValue: '10.0.2.2',
);
const _authPort = int.fromEnvironment(
  'TACOPOS_AUTH_EMULATOR_PORT',
  defaultValue: 9391,
);
const _firestorePort = int.fromEnvironment(
  'TACOPOS_FIRESTORE_EMULATOR_PORT',
  defaultValue: 9390,
);
const _functionsPort = int.fromEnvironment(
  'TACOPOS_FUNCTIONS_EMULATOR_PORT',
  defaultValue: 9392,
);
const _restaurantId = AppConstants.restaurantId;
const _branchId = AppConstants.defaultBranchId;
const _orderId = 'android-revoked-capture-integration';
const _waiterEmail = 'revocation-waiter@example.invalid';
const _adminEmail = 'revocation-admin@example.invalid';
const _testPassword = 'emulator-only-password';
const _otherCaptureId = 'other-device-capture-pending';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Android repository blocks a server-resolved generation, preserves its draft, and recovers exactly once',
    (_) async {
      final FirebaseOptions demoOptions = FirebaseOptions(
        apiKey: DefaultFirebaseOptions.android.apiKey,
        appId: '1:000000000000:android:000000000000000000000001',
        messagingSenderId: '000000000000',
        projectId: _projectId,
      );
      final app =
          Firebase.apps
              .where((candidate) => candidate.name == 'capture-revocation-demo')
              .isEmpty
          ? await Firebase.initializeApp(
              name: 'capture-revocation-demo',
              options: demoOptions,
            )
          : Firebase.app('capture-revocation-demo');
      expect(
        app.options.projectId,
        _projectId,
        reason: 'Test must never target production.',
      );

      final auth = FirebaseAuth.instanceFor(app: app);
      auth.useAuthEmulator(_emulatorHost, _authPort);
      final firestore = FirebaseFirestore.instanceFor(app: app);
      firestore.useFirestoreEmulator(_emulatorHost, _firestorePort);
      final functions = FirebaseFunctions.instanceFor(
        app: app,
        region: 'us-central1',
      )..useFunctionsEmulator(_emulatorHost, _functionsPort);

      final waiter = await auth.signInWithEmailAndPassword(
        email: _waiterEmail,
        password: _testPassword,
      );
      final waiterUid = waiter.user!.uid;
      final restaurant = firestore.collection('restaurants').doc(_restaurantId);
      final orderRef = restaurant.collection('orders').doc(_orderId);
      final orderSnapshot = await orderRef.get(
        const GetOptions(source: Source.server),
      );
      expect(orderSnapshot.exists, isTrue);

      AppSession.instance.signIn(
        _employee(
          id: 'revocation-waiter',
          name: 'Mesero de prueba',
          canTakeOrders: true,
        ),
        initialBranch: const Branch(
          id: _branchId,
          name: 'Sucursal demo',
          normalizedName: _branchId,
          active: true,
          sortOrder: 1,
          restaurantId: _restaurantId,
          restaurantName: 'Demo aislado',
        ),
        startPresence: false,
      );

      final support = await getApplicationSupportDirectory();
      final databasePath = path.join(
        support.path,
        'capture-revocation-demo.db',
      );
      databaseFactoryIo.deleteDatabase(databasePath);
      final database = await databaseFactoryIo.openDatabase(databasePath);
      final store = LocalOrderCaptureStore(database: database);
      var intentionallyLoseFirstResponse = true;
      final submitter = LocalOrderCaptureSubmitter.fake(
        (submission) async {
          final result = await functions
              .httpsCallable('submitLocalOrderCapture')
              .call(submission.toMap());
          if (intentionallyLoseFirstResponse) {
            intentionallyLoseFirstResponse = false;
            throw StateError('Synthetic response loss after server commit');
          }
          return Map<String, dynamic>.from(result.data as Map);
        },
        resolve: (submission) async => Map<String, dynamic>.from(
          (await functions
                      .httpsCallable('resolveLocalOrderCaptureSubmission')
                      .call(submission.toMap()))
                  .data
              as Map,
        ),
        begin: (payload) async => Map<String, dynamic>.from(
          (await functions
                      .httpsCallable('beginLocalOrderCapture')
                      .call(payload))
                  .data
              as Map,
        ),
        markChanged: (payload) async => Map<String, dynamic>.from(
          (await functions
                      .httpsCallable('markLocalOrderCaptureChanged')
                      .call(payload))
                  .data
              as Map,
        ),
      );
      final repository = _RevocationTestRepository(
        firestore: firestore,
        auth: auth,
        localOrderCaptureStore: store,
        localOrderCaptureSubmitter: submitter,
      );

      final oldGeneration = await repository.ensureLocalOrderCaptureSession(
        orderId: _orderId,
        restaurantId: _restaurantId,
        branchId: _branchId,
        forceServerValidation: true,
      );
      final line = _draftLine(uid: waiterUid, id: 'revoked-draft-line');
      await repository.captureProductLocally(
        line: line,
        operationId: 'revoked-draft-tap',
      );
      final resolvedSnapshot = Completer<void>();
      final cacheSnapshot = Completer<void>();
      final remoteSessionListener = repository
          .watchLocalOrderCaptureSession(
            orderId: _orderId,
            restaurantId: _restaurantId,
            captureSessionId: oldGeneration,
          )
          .listen((snapshot) {
            if (snapshot.metadata.isFromCache && !cacheSnapshot.isCompleted) {
              cacheSnapshot.complete();
            }
            if (!snapshot.metadata.isFromCache &&
                snapshot.data()?['state'] == 'resolved' &&
                !resolvedSnapshot.isCompleted) {
              resolvedSnapshot.complete();
            }
          });
      expect(
        await store.hasCaptureSessionLocalChanges(
          restaurantId: _restaurantId,
          branchId: _branchId,
          orderId: _orderId,
          deviceUid: waiterUid,
          captureSessionId: oldGeneration,
        ),
        isTrue,
      );

      // Firestore goes offline on the Android client while the admin resolves
      // the generation through the separate Functions channel.
      await firestore.disableNetwork();
      await cacheSnapshot.future.timeout(const Duration(seconds: 10));
      await auth.signOut();
      await auth.signInWithEmailAndPassword(
        email: _adminEmail,
        password: _testPassword,
      );
      final resolution = Map<String, dynamic>.from(
        (await functions.httpsCallable('resolveStaleLocalOrderCapture').call({
              'restaurantId': _restaurantId,
              'branchId': _branchId,
              'orderId': _orderId,
              'captureSessionId': oldGeneration,
              'reason':
                  'La tablet de prueba se desconecto y fue confirmada fuera de uso.',
            })).data
            as Map,
      );
      expect(resolution['state'], 'resolved');

      await auth.signOut();
      await auth.signInWithEmailAndPassword(
        email: _waiterEmail,
        password: _testPassword,
      );
      await firestore.enableNetwork();
      await resolvedSnapshot.future.timeout(const Duration(seconds: 20));
      await remoteSessionListener.cancel();

      await expectLater(
        repository.ensureLocalOrderCaptureSession(
          orderId: _orderId,
          restaurantId: _restaurantId,
          branchId: _branchId,
          forceServerValidation: true,
        ),
        throwsA(isA<LocalOrderCaptureAuthorizationRevoked>()),
      );
      final revokedMetadata = await store.getCaptureSessionMetadata(
        restaurantId: _restaurantId,
        branchId: _branchId,
        orderId: _orderId,
        deviceUid: waiterUid,
      );
      expect(revokedMetadata?['state'], 'revoked');
      expect(
        (await store.loadLines(
          restaurantId: _restaurantId,
          branchId: _branchId,
          orderId: _orderId,
        )).single.qty,
        1,
      );
      await expectLater(
        store.addTap(
          _draftLine(uid: waiterUid, id: 'forbidden-old-generation-tap'),
          operationId: 'forbidden-old-generation-operation',
          captureSessionId: oldGeneration,
        ),
        throwsA(isA<LocalOrderCaptureAuthorizationRevoked>()),
      );

      final newGeneration = await repository.recoverRevokedLocalOrderCapture(
        orderId: _orderId,
        restaurantId: _restaurantId,
        branchId: _branchId,
        revokedCaptureSessionId: oldGeneration,
      );
      expect(newGeneration, isNot(oldGeneration));
      expect(
        (await store.loadLines(
          restaurantId: _restaurantId,
          branchId: _branchId,
          orderId: _orderId,
        )).single.qty,
        1,
      );
      await repository.captureProductLocally(
        line: _draftLine(uid: waiterUid, id: 'new-generation-line'),
        operationId: 'new-generation-tap',
      );

      final beforeSend = await orderRef.get(
        const GetOptions(source: Source.server),
      );
      expect(beforeSend.data()?['pendingCaptureCount'], 2);
      expect(beforeSend.data()?['captureSessions'], isNull);
      expect(beforeSend.data()?['captureCoordinatorRevision'], greaterThan(0));
      final oldSession = await orderRef
          .collection('captureSessions')
          .doc(oldGeneration)
          .get(const GetOptions(source: Source.server));
      expect(oldSession.data()?['state'], 'resolved');
      final otherSession = await orderRef
          .collection('captureSessions')
          .doc(_otherCaptureId)
          .get(const GetOptions(source: Source.server));
      expect(otherSession.data()?['state'], 'pending');

      final accepted = await repository.submitLocalOrderCapture(
        orderId: _orderId,
        restaurantId: _restaurantId,
        branchId: _branchId,
        sendToKitchen: true,
      );
      expect(accepted, 1);
      final newSession = await orderRef
          .collection('captureSessions')
          .doc(newGeneration)
          .get(const GetOptions(source: Source.server));
      expect(newSession.data()?['state'], 'resolved');
      final afterSend = await orderRef.get(
        const GetOptions(source: Source.server),
      );
      expect(afterSend.data()?['pendingCaptureCount'], 1);
      final otherSessionAfterSend = await orderRef
          .collection('captureSessions')
          .doc(_otherCaptureId)
          .get(const GetOptions(source: Source.server));
      expect(otherSessionAfterSend.data()?['state'], 'pending');
      final items = await orderRef
          .collection('items')
          .get(const GetOptions(source: Source.server));
      expect(items.docs, hasLength(1));
      expect(items.docs.single.data()['qty'], 2);
      final batches = await orderRef
          .collection('kitchenBatches')
          .get(const GetOptions(source: Source.server));
      expect(batches.docs, hasLength(1));

      // Exercise the harder recovery race: an immutable outbox exists, its
      // callable result is unknown, and an administrator resolves that
      // generation before the originating Android client retries.
      final uncertainGeneration = await repository
          .ensureLocalOrderCaptureSession(
            orderId: _orderId,
            restaurantId: _restaurantId,
            branchId: _branchId,
            forceServerValidation: true,
          );
      await repository.captureProductLocally(
        line: _draftLine(uid: waiterUid, id: 'uncertain-revoked-line'),
        operationId: 'uncertain-revoked-tap',
      );
      final uncertainSubmission = await store.freeze(
        restaurantId: _restaurantId,
        branchId: _branchId,
        orderId: _orderId,
        sendToKitchen: true,
        captureSessionId: uncertainGeneration,
      );

      await auth.signOut();
      await auth.signInWithEmailAndPassword(
        email: _adminEmail,
        password: _testPassword,
      );
      await functions.httpsCallable('resolveStaleLocalOrderCapture').call({
        'restaurantId': _restaurantId,
        'branchId': _branchId,
        'orderId': _orderId,
        'captureSessionId': uncertainGeneration,
        'reason': 'Resolución sintética antes de reintentar el outbox.',
      });
      await auth.signOut();
      await auth.signInWithEmailAndPassword(
        email: _waiterEmail,
        password: _testPassword,
      );
      await expectLater(
        repository.ensureLocalOrderCaptureSession(
          orderId: _orderId,
          restaurantId: _restaurantId,
          branchId: _branchId,
          forceServerValidation: true,
        ),
        throwsA(isA<LocalOrderCaptureAuthorizationRevoked>()),
      );
      await expectLater(
        repository.submitLocalOrderCapture(
          orderId: _orderId,
          restaurantId: _restaurantId,
          branchId: _branchId,
          sendToKitchen: true,
        ),
        throwsA(isA<LocalOrderCaptureSafelyAborted>()),
      );
      expect(
        await store.pendingSubmission(
          restaurantId: _restaurantId,
          branchId: _branchId,
          orderId: _orderId,
        ),
        isNull,
        reason: 'Only the authoritative aborted marker releases this outbox.',
      );
      expect(
        (await store.loadLines(
          restaurantId: _restaurantId,
          branchId: _branchId,
          orderId: _orderId,
        )).single.id,
        'uncertain-revoked-line',
        reason: 'The immutable outbox release must preserve the draft line.',
      );
      final abortedMarker = await functions
          .httpsCallable('resolveLocalOrderCaptureSubmission')
          .call(uncertainSubmission.toMap());
      expect((abortedMarker.data as Map)['state'], 'aborted');

      final recoveredGeneration = await repository
          .recoverRevokedLocalOrderCapture(
            orderId: _orderId,
            restaurantId: _restaurantId,
            branchId: _branchId,
            revokedCaptureSessionId: uncertainGeneration,
          );
      expect(recoveredGeneration, isNot(uncertainGeneration));
      expect(
        await repository.submitLocalOrderCapture(
          orderId: _orderId,
          restaurantId: _restaurantId,
          branchId: _branchId,
          sendToKitchen: true,
        ),
        1,
      );
      final finalOrder = await orderRef.get(
        const GetOptions(source: Source.server),
      );
      expect(finalOrder.data()?['total'], 75);
      expect(finalOrder.data()?['pendingCaptureCount'], 1);
      final finalItems = await orderRef
          .collection('items')
          .get(const GetOptions(source: Source.server));
      expect(finalItems.docs, hasLength(2));
      expect(
        finalItems.docs.fold<int>(
          0,
          (totalQty, item) => totalQty + (item.data()['qty'] as num).toInt(),
        ),
        3,
      );
      final finalBatches = await orderRef
          .collection('kitchenBatches')
          .get(const GetOptions(source: Source.server));
      expect(finalBatches.docs, hasLength(2));

      AppSession.instance.signOut();
      await auth.signOut();
      await firestore.terminate();
      await database.close();
      databaseFactoryIo.deleteDatabase(databasePath);
      await app.delete();
    },
  );
}

/// The test exercises capture authorization and server submission against the
/// Android Firestore/Functions SDKs. Order-total reconciliation is covered by
/// the Flutter regression suite; running that transaction here triggers the
/// Android Firestore 6.8.0 transaction EventChannel teardown race after the
/// server has already committed the test submission.
class _RevocationTestRepository extends TacoPosRepository {
  _RevocationTestRepository({
    required super.firestore,
    required super.auth,
    required super.localOrderCaptureStore,
    required super.localOrderCaptureSubmitter,
  });

  @override
  Future<void> recalculateOrderTotal(String orderId) async {}
}

Employee _employee({
  required String id,
  required String name,
  required bool canTakeOrders,
}) => Employee(
  id: id,
  name: name,
  active: true,
  pin: '',
  canTakeOrders: canTakeOrders,
  canCharge: false,
  canViewKitchen: false,
  canViewAdmin: false,
  canManageProducts: false,
  canManageTables: false,
  canManagePlatforms: false,
  canManageEmployees: false,
  canManageCash: false,
  canAuthorizeCashWithdrawals: false,
  canOpenKitchen: false,
  canCloseKitchen: false,
  canViewKitchenReports: false,
  canViewKitchenHourlySalesComparison: false,
  canManageKitchenStock: false,
  canCancelOrders: false,
  canCancelPayments: false,
  canCancelItems: false,
  canApproveKitchenCancellations: false,
  canViewLiveOperations: false,
  canControlLiveOperations: false,
  defaultRestaurantId: _restaurantId,
  defaultBranchId: _branchId,
);

LocalOrderCaptureLine _draftLine({required String uid, required String id}) =>
    LocalOrderCaptureLine(
      id: id,
      restaurantId: _restaurantId,
      restaurantName: 'Demo aislado',
      branchId: _branchId,
      branchName: 'Sucursal demo',
      orderId: _orderId,
      tableId: '',
      tableName: '',
      tableIds: const [],
      tableNames: const [],
      tableGroupLabel: '',
      deviceUid: uid,
      employeeId: 'revocation-waiter',
      employeeName: 'Mesero de prueba',
      personNumber: 1,
      personName: 'Persona 1',
      productId: 'revocation-test-taco',
      productName: 'Taco de prueba',
      categoryId: 'tacos',
      categoryName: 'Tacos',
      qty: 1,
      unitPrice: 25,
      notes: '',
      sendToKitchen: true,
      affectsKitchenStock: false,
      kitchenStockItemId: null,
      kitchenStockItemName: null,
      kitchenStockUnit: null,
      stockConsumptionQty: null,
      recipeItems: const [],
      appliedPlatformId: null,
      appliedPlatformName: null,
      priceSource: 'store',
      capturedAtMicros: DateTime.now().microsecondsSinceEpoch,
    );

import 'package:cloud_functions/cloud_functions.dart';

import '../core/orders/local_order_capture.dart';

const _useFirebaseEmulators = bool.fromEnvironment(
  'TACOPOS_FIREBASE_EMULATORS',
  defaultValue: false,
);

class LocalOrderCaptureSubmitter {
  LocalOrderCaptureSubmitter._(
    this._call,
    this._resolve,
    this._begin,
    this._markChanged,
    this._discard,
    this._adminResolve,
  );

  factory LocalOrderCaptureSubmitter.production({
    FirebaseFunctions? functions,
  }) {
    Future<Map<String, dynamic>> callRaw(
      String name,
      Map<String, dynamic> payload,
    ) async {
      final instance =
          functions ?? FirebaseFunctions.instanceFor(region: 'us-central1');
      final response = await instance
          .httpsCallable(
            name,
            options: HttpsCallableOptions(
              // Functions Emulator deliberately disables App Check
              // enforcement; requesting a limited-use production token in
              // this isolated demo mode would require a real provider/service.
              // Release builds keep limited-use App Check tokens enabled.
              limitedUseAppCheckToken: !_useFirebaseEmulators,
            ),
          )
          .call(payload);
      if (response.data is! Map) {
        throw StateError('El servidor devolvio una respuesta invalida.');
      }
      return Map<String, dynamic>.from(response.data as Map);
    }

    Future<Map<String, dynamic>> callSubmission(
      String name,
      LocalOrderCaptureSubmission submission,
    ) => callRaw(name, submission.toMap());

    return LocalOrderCaptureSubmitter._(
      (submission) => callSubmission('submitLocalOrderCapture', submission),
      (submission) =>
          callSubmission('resolveLocalOrderCaptureSubmission', submission),
      (payload) => callRaw('beginLocalOrderCapture', payload),
      (payload) => callRaw('markLocalOrderCaptureChanged', payload),
      (payload) => callRaw('discardLocalOrderCapture', payload),
      (payload) => callRaw('resolveStaleLocalOrderCapture', payload),
    );
  }

  factory LocalOrderCaptureSubmitter.fake(
    Future<Map<String, dynamic>> Function(
      LocalOrderCaptureSubmission submission,
    )
    call, {
    Future<Map<String, dynamic>> Function(
      LocalOrderCaptureSubmission submission,
    )?
    resolve,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)? begin,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
    markChanged,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
    discard,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
    adminResolve,
  }) => LocalOrderCaptureSubmitter._(
    call,
    resolve ??
        (_) => Future.error(
          StateError('La resolucion de envios no esta disponible.'),
        ),
    begin ??
        (_) => Future.error(
          StateError('El registro remoto de captura no esta disponible.'),
        ),
    markChanged ??
        (_) => Future.error(
          StateError('La confirmacion del borrador local no esta disponible.'),
        ),
    discard ??
        (_) => Future.error(
          StateError('El descarte remoto de captura no esta disponible.'),
        ),
    adminResolve ??
        (_) => Future.error(
          StateError('La resolucion administrativa no esta disponible.'),
        ),
  );

  final Future<Map<String, dynamic>> Function(
    LocalOrderCaptureSubmission submission,
  )
  _call;
  final Future<Map<String, dynamic>> Function(
    LocalOrderCaptureSubmission submission,
  )
  _resolve;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)
  _begin;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)
  _markChanged;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)
  _discard;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)
  _adminResolve;

  Future<Map<String, dynamic>> submit(LocalOrderCaptureSubmission submission) =>
      _call(submission);

  Future<Map<String, dynamic>> resolve(
    LocalOrderCaptureSubmission submission,
  ) => _resolve(submission);

  Future<Map<String, dynamic>> begin(Map<String, dynamic> payload) =>
      _begin(payload);

  Future<Map<String, dynamic>> markChanged(Map<String, dynamic> payload) =>
      _markChanged(payload);

  Future<Map<String, dynamic>> discard(Map<String, dynamic> payload) =>
      _discard(payload);

  Future<Map<String, dynamic>> adminResolve(Map<String, dynamic> payload) =>
      _adminResolve(payload);
}

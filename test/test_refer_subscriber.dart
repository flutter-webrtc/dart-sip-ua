import 'package:test/test.dart';

import 'package:sip_ua/src/config.dart';
import 'package:sip_ua/src/constants.dart';
import 'package:sip_ua/src/event_manager/event_manager.dart';
import 'package:sip_ua/src/event_manager/internal_events.dart';
import 'package:sip_ua/src/rtc_session.dart';
import 'package:sip_ua/src/rtc_session/refer_subscriber.dart';
import 'package:sip_ua/src/sip_message.dart';
import 'package:sip_ua/src/ua.dart';
import 'package:sip_ua/src/uri.dart';

/// Only the members a REFER touches.
class _Fake {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUA extends _Fake implements UA {
  @override
  final Settings configuration = Settings()
    ..uri = URI('sip', 'alice', 'example.com');
}

class _FakeRequest extends _Fake implements OutgoingRequest {
  @override
  int? cseq = 2;
}

/// Keeps the handlers of the REFER, so a test can play the other side.
class _FakeSession extends _Fake implements RTCSession {
  late EventManager handlers;

  @override
  final UA ua = _FakeUA();

  @override
  String? get contact => '<sip:alice@192.0.2.1;transport=ws>';

  @override
  OutgoingRequest sendRequest(SipMethod method,
      [Map<String, dynamic>? options]) {
    expect(method, SipMethod.REFER);
    handlers = options!['eventHandlers'];
    return _FakeRequest();
  }
}

IncomingResponse _response(int status, String reason) => IncomingResponse()
  ..status_code = status
  ..reason_phrase = reason;

void _expectCause(
    EventReferRequestFailed event, String cause, int? status, String? reason) {
  expect(event.cause?.cause, cause);
  expect(event.cause?.status_code, status);
  expect(event.cause?.reason_phrase, reason);
}

List<void Function()> testFunctions = <void Function()>[
  () => group('ReferSubscriber', () {
        late _FakeSession session;
        late List<EventReferRequestFailed> failed;
        late List<EventReferRequestSucceeded> succeeded;

        setUp(() {
          session = _FakeSession();
          failed = <EventReferRequestFailed>[];
          succeeded = <EventReferRequestSucceeded>[];
          ReferSubscriber(session)
            ..on(EventReferRequestFailed(), failed.add)
            ..on(EventReferRequestSucceeded(), succeeded.add)
            ..sendRefer(URI('sip', 'bob', 'example.com'), <String, dynamic>{});
        });

        test('reports an accepted REFER as succeeded', () {
          IncomingResponse response = _response(202, 'Accepted');
          session.handlers.emit(EventOnSuccessResponse(response: response));
          expect(succeeded.single.response, same(response));
          expect(failed, isEmpty);
        });

        test('reports a refused REFER with its status and reason', () {
          IncomingResponse response = _response(603, 'Decline');
          session.handlers.emit(EventOnErrorResponse(response: response));
          expect(failed.single.response, same(response));
          _expectCause(failed.single, CausesType.REJECTED, 603, 'Decline');
          expect(succeeded, isEmpty);
        });

        test('reports a dialog error with the response that caused it', () {
          IncomingResponse response =
              _response(481, 'Call/Transaction Does Not Exist');
          session.handlers.emit(EventOnDialogError(response: response));
          expect(failed.single.response, same(response));
          _expectCause(failed.single, CausesType.DIALOG_ERROR, 481,
              'Call/Transaction Does Not Exist');
        });

        test('reports a REFER without an answer', () {
          session.handlers.emit(EventOnRequestTimeout());
          _expectCause(failed.single, CausesType.REQUEST_TIMEOUT, null, null);
          expect(failed.single.response, isNull);
        });

        test('reports a lost connection', () {
          session.handlers.emit(EventOnTransportError());
          _expectCause(failed.single, CausesType.CONNECTION_ERROR, null, null);
        });
      }),
];

void main() {
  for (Function func in testFunctions) {
    func();
  }
}

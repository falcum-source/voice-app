import 'dart:js_interop';

@JS('destinovaSecrets.read')
external JSPromise<JSString?> _read(JSString name);

@JS('destinovaSecrets.save')
external JSPromise<JSAny?> _save(JSString name, JSString? value);

Future<String?> read(String name) async => (await _read(name.toJS).toDart)?.toDart;

Future<void> save(String name, String? value) async {
  await _save(name.toJS, value?.toJS).toDart;
}

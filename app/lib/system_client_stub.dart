import 'package:http/http.dart' as http;

// The web client already uses the browser's network stack.
http.Client Function()? get systemClient => null;

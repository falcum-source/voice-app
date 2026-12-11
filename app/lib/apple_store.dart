// Buying in the iPhone app: Apple's in-app purchases (StoreKit 2). Each purchase is sent to the server as Apple
// signed it (a JWS), and the server checks and records it (server/apple-store.mjs, shop.mjs) for the account it was
// bought for (its appAccountToken: your account's id). Only then is it marked done with Apple, so one that didn't reach
// the server comes back the next time the app starts. Nothing here on the website, Android or Windows (Stripe there).
export 'apple_store_io.dart' if (dart.library.js_interop) 'apple_store_web.dart';

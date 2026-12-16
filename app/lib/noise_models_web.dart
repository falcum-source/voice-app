// The website cleans the microphone with RNNoise in the browser (web/noise/): no models to fetch.

bool get androidNoiseModels => false;

/// The folder with the noise removal [engine]'s model: none on the website.
Future<String?> noiseModelDirIfHere(int engine) async => null;

/// Fetches the noise removal [engine]'s model: none on the website.
Future<String?> fetchNoiseModel(int engine) async => null;

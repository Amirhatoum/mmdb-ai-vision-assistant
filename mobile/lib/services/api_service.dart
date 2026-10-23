import 'package:http/http.dart' as http;
import 'dart:io';
class ApiService {
  final String baseUrl = 'http://10.0.2.2:8080';

  Future<http.Response> checkHealth() async {
    final url = Uri.parse('$baseUrl/health');
    return await http.get(url);
  }

  Future<http.Response> uploadFrame(String imagePath) async {
  final url = Uri.parse('$baseUrl/upload-frame');

  return await http.post(
    url,
    headers: {'Content-Type': 'image/jpeg'},
    body: await File(imagePath).readAsBytes(),
  );
}
}
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class CloudDoc {
  const CloudDoc(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;
}

class CloudStore {
  CloudStore._(this._uid);
  final String _uid;

  static Future<CloudStore> open() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Not signed in');
    return CloudStore._(user.uid);
  }

  CollectionReference<Map<String, dynamic>> _col(String name) =>
      FirebaseFirestore.instance.collection('users').doc(_uid).collection(name);

  Future<List<CloudDoc>> loadAll(String name) async {
    final snap = await _col(name).get();
    final docs = [for (final d in snap.docs) CloudDoc(d.id, d.data())];
    docs.sort((a, b) => a.id.compareTo(b.id));
    return docs;
  }

  void save(String name, String id, Map<String, dynamic> data) {
    _col(name).doc(id).set(data).catchError((Object e) {
      debugPrint('Firestore save failed ($name/$id): $e');
    });
  }

  void delete(String name, String id) {
    _col(name).doc(id).delete().catchError((Object e) {
      debugPrint('Firestore delete failed ($name/$id): $e');
    });
  }
}

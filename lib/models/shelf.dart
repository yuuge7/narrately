/// A named group of books the user puts together by hand.
class Shelf {
  final String id;
  final String name;

  const Shelf({required this.id, required this.name});

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
    };
  }

  factory Shelf.fromMap(Map<String, dynamic> map) {
    return Shelf(
      id: map['id'] as String,
      name: map['name'] as String,
    );
  }
}

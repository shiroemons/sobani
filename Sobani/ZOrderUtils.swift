import Foundation

/// Z-order 配列操作のユーティリティ
enum ZOrderUtils {
    /// 要素を配列の先頭（最前面）に移動。配列にない要素は追加しない
    static func moveToFront<T: AnyObject>(_ element: T, in array: [T]) -> [T] {
        guard let index = array.firstIndex(where: { $0 === element }), index != array.startIndex else { return array }
        var result = array
        result.remove(at: index)
        result.insert(element, at: 0)
        return result
    }

    /// 要素を配列内で1つ前方（先頭方向）に移動
    static func moveForward<T: AnyObject>(
        _ element: T, in array: [T], including matches: (T) -> Bool = { _ in true }
    ) -> [T] {
        guard let currentIndex = array.firstIndex(where: { $0 === element }),
              let next = array[..<currentIndex].lastIndex(where: matches) else { return array }
        var result = array
        result.swapAt(currentIndex, next)
        return result
    }

    /// 要素を配列内で1つ後方（末尾方向）に移動
    static func moveBackward<T: AnyObject>(
        _ element: T, in array: [T], including matches: (T) -> Bool = { _ in true }
    ) -> [T] {
        guard let currentIndex = array.firstIndex(where: { $0 === element }),
              let next = array[(currentIndex + 1)...].firstIndex(where: matches) else { return array }
        var result = array
        result.swapAt(currentIndex, next)
        return result
    }

    /// 要素を配列の末尾（最背面）に移動。配列にない要素は追加しない
    static func moveToBack<T: AnyObject>(_ element: T, in array: [T]) -> [T] {
        guard let index = array.firstIndex(where: { $0 === element }), index != array.count - 1 else { return array }
        var result = array
        result.remove(at: index)
        result.append(element)
        return result
    }
}

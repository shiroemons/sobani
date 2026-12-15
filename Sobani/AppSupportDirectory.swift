import Foundation
import os.log

enum AppSupportDirectory {
    static func url(baseDirectory: URL?, logger: Logger) -> URL? {
        let fm = FileManager.default
        let appDir: URL
        if let base = baseDirectory {
            appDir = base
        } else {
            guard let appSupport = fm.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first else { return nil }
            appDir = appSupport.appendingPathComponent(AppConstants.appName)
        }
        do {
            try fm.createDirectory(at: appDir, withIntermediateDirectories: true)
        } catch {
            logger.error("Failed to create app support directory: \(error.localizedDescription)")
        }
        return appDir
    }

    static func ensureSubdirectory(_ name: String, in baseURL: URL, logger: Logger) -> URL {
        let subdir = baseURL.appendingPathComponent(name)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: subdir, withIntermediateDirectories: true)
        } catch {
            logger.error("Failed to create \(name) directory: \(error.localizedDescription)")
        }
        return subdir
    }
}

extension URL {
    /// 大文字小文字や Unicode 正規化の違いで、異なるパスが同じファイルを指すことがある。
    nonisolated func isSameFile(as other: URL) -> Bool {
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let lhsID = try? resourceValues(forKeys: key).fileResourceIdentifier,
              let rhsID = try? other.resourceValues(forKeys: key).fileResourceIdentifier else {
            return false
        }
        return lhsID.isEqual(rhsID)
    }
}

/// ファイル名・パスの無害化。カレントディレクトリに依存しないよう、純粋な文字列処理で行う。
enum PathSanitizer {
    /// ファイル名として使えない名前（ディレクトリ自身・親ディレクトリ・ルートを指す）
    private static let reservedNames: Set<String> = ["", ".", "..", "/"]
    private static let invalidCharacters = CharacterSet(charactersIn: "/\\:*?\"<>|\0").union(.controlCharacters)
    /// ファイル名の UTF-8 バイト数の上限。ファイルシステムの 255 バイト制限から ".json" の分を引いた値。
    /// これより短い名前は従来も保存できていたため、既存のプリセットファイルとの対応が変わらない。
    static let maxNameByteCount = 250
    /// 切り詰め時に残す拡張子の最大バイト数（これより長い「拡張子」は名前の一部として扱う）
    private static let maxPreservedExtensionByteCount = 16

    /// `directory` 直下のファイルを指す安全な URL を返す。パストラバーサルを防ぐ。
    ///
    /// `name` にパス区切りが含まれる場合は最終要素だけを使う（`"subdir/file.png"` → `"file.png"`）。
    /// 最終要素が空・`.`・`..`・`/` になる場合や、NUL 文字を含む場合は nil。
    static func safeURL(name: String, in directory: URL) -> URL? {
        guard !name.contains("\0") else { return nil }
        let component = lastPathComponent(of: name)
        guard !reservedNames.contains(component) else { return nil }
        let url = directory.appendingPathComponent(component)
        // 念のため、正規化後も directory の直下であることを確認する。
        // `standardizedFileURL` は実在するパスだけ `/private` を除去するなどファイルシステムに依存し、
        // 未作成のファイルと比較が食い違うため、字句的に `.` / `..` を解決する `standardized` を使う。
        guard url.standardized.deletingLastPathComponent().path == directory.standardized.path else {
            return nil
        }
        return url
    }

    /// ファイル名に使えない文字を `_` に置き換え、長すぎる名前を切り詰める。
    ///
    /// 結果が空・`.`・`..` になる場合は nil。
    static func safeName(from name: String) -> String? {
        let sanitized = name.components(separatedBy: invalidCharacters).joined(separator: "_")
        let truncated = truncatedToByteLimit(sanitized)
        guard !reservedNames.contains(truncated) else { return nil }
        return truncated
    }

    /// パスの最終要素を返す（末尾の `/` は無視する。空文字列は空、`/` のみなら `/`）。
    ///
    /// `URL(fileURLWithPath:)` と違いカレントディレクトリに依存しない。
    static func lastPathComponent(of path: String) -> String {
        guard let last = path.split(separator: "/").last else {
            return path.isEmpty ? "" : "/"
        }
        return String(last)
    }

    /// ファイル名を本体と拡張子（先頭の `.` を含む。なければ空文字）に分ける。
    /// 先頭のドット（隠しファイル）は拡張子の区切りとみなさない。
    static func splitExtension(_ name: String) -> (base: String, ext: String) {
        guard let dotIndex = name.lastIndex(of: "."), dotIndex != name.startIndex else {
            return (name, "")
        }
        return (String(name[..<dotIndex]), String(name[dotIndex...]))
    }

    /// UTF-8 のバイト数が `maxByteCount` 以下になるよう文字境界で切り詰める。
    static func truncate(_ string: String, maxByteCount: Int) -> String {
        guard maxByteCount > 0 else { return "" }
        guard string.utf8.count > maxByteCount else { return string }
        return prefix(of: string, maxByteCount: maxByteCount)
    }

    /// UTF-8 のバイト数が上限を超える場合、文字境界で切り詰める。短い拡張子は残す。
    private static func truncatedToByteLimit(_ name: String) -> String {
        guard name.utf8.count > maxNameByteCount else { return name }
        let (base, suffix) = splitExtension(name)
        if suffix.utf8.count > 1, suffix.utf8.count <= maxPreservedExtensionByteCount {
            return prefix(of: base, maxByteCount: maxNameByteCount - suffix.utf8.count) + suffix
        }
        return prefix(of: name, maxByteCount: maxNameByteCount)
    }

    private static func prefix(of string: String, maxByteCount: Int) -> String {
        var result = ""
        var byteCount = 0
        for character in string {
            let size = character.utf8.count
            guard byteCount + size <= maxByteCount else { break }
            result.append(character)
            byteCount += size
        }
        return result
    }
}

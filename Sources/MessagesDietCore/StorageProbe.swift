import Foundation
import FileProbe

/// Asks the filesystem whether two files already share their blocks (APFS clones).
public enum StorageProbe {
    public static func physicalOffset(of url: URL) -> Int64? {
        var offset: Int64 = -1
        url.path.withCString { pointer in
            offset = md_first_physical_offset(pointer)
        }
        return offset >= 0 ? offset : nil
    }
}

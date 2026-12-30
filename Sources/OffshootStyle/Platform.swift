// The Mac and the iPhone have the same text system under different names.
#if canImport(AppKit)
import AppKit
package typealias PlatformColor = NSColor
package typealias PlatformFont = NSFont
package typealias TextEditActions = NSTextStorageEditActions
#else
import UIKit
package typealias PlatformColor = UIColor
package typealias PlatformFont = UIFont
package typealias TextEditActions = NSTextStorage.EditActions
#endif

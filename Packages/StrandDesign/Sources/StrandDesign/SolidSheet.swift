import SwiftUI

extension View {
    /// The page colour behind a sheet. At half height the system draws a sheet as clear glass, and the page under it
    /// shows through the words. Goes on the sheet's content, beside its detents.
    @ViewBuilder public func solidSheet() -> some View {
        if #available(iOS 16.4, macOS 13.3, watchOS 10, *) {
            presentationBackground(StrandPalette.surfaceBase)
        } else {
            self
        }
    }
}

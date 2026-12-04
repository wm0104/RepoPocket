import SwiftUI

extension View {
    /// Match the in-app small corner on presented sheets (iOS 16.4+).
    /// Older systems keep their native sheet corner.
    @ViewBuilder func appSheetCornerRadius(_ radius: CGFloat = 10) -> some View {
        if AppGlass.isAvailable {
            self
        } else if #available(iOS 16.4, *) {
            self.presentationCornerRadius(radius)
        } else {
            self
        }
    }
}

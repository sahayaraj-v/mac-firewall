import AppKit
import SwiftUI

struct AppIconView: View {
    let path: String?
    let isSystemApp: Bool
    var size: CGFloat = 28

    var body: some View {
        let image = AppIconCache.shared.icon(forPath: path, isSystemDaemon: isSystemApp)
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

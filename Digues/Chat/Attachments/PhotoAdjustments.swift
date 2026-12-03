import SwiftUI

struct PhotoAdjustments: View {
    let preview: UIImage?
    let apply: (Double, Double, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var brightness = 0.0
    @State private var contrast = 1.0
    @State private var saturation = 1.0

    var body: some View {
        VStack {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .saturation(saturation).contrast(contrast).brightness(brightness)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading) {
                Text("Brightness").fixedSize(horizontal: true, vertical: false)
                Slider(value: $brightness, in: -0.5...0.5).accessibilityLabel("Brightness")
                Text("Contrast").fixedSize(horizontal: true, vertical: false)
                Slider(value: $contrast, in: 0...2).accessibilityLabel("Contrast")
                Text("Saturation").fixedSize(horizontal: true, vertical: false)
                Slider(value: $saturation, in: 0...2).accessibilityLabel("Saturation")
            }.padding(.horizontal)
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .glassEffect().accessibilityLabel("Cancel")
                Spacer()
                Button {
                    if brightness != 0 || contrast != 1 || saturation != 1 { apply(brightness, contrast, saturation) }
                    dismiss()
                } label: {
                    Image(systemName: "checkmark").frame(width: 44, height: 44)
                }
                .glassEffect(.regular.tint(.blue)).accessibilityLabel("Done")
            }.padding(.horizontal)
        }
        .background(.black).preferredColorScheme(.dark)
    }
}

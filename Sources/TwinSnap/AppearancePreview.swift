import SwiftUI
import TwinSnapCore

/// A scaled pair of sample windows. Dragging the handle changes only this view's split ratio.
struct AppearancePreview: View {
    let preferences: Preferences

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var split = 0.5
    @ViewState private var dragStart: Double?
    @ViewState private var hovered = false

    private var accent: Color {
        Color(nsColor:preferences.effectiveAccent(isDark:colorScheme == .dark).color)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(L10n.text("실시간 미리보기")).font(.system(size:15,weight:.semibold))
            GeometryReader { proxy in
                desktop(size:proxy.size)
            }
            .frame(height:252)
            Text(L10n.text("가운데 손잡이를 끌어 비율을 바꿔 보세요."))
                .font(.system(size:13)).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }
    }

    private func desktop(size: CGSize) -> some View {
        // Convert points to preview coordinates uniformly so relative dimensions stay visible.
        let scale = min(size.width/400, size.height/270)
        let screen = CGRect(origin:.zero,size:size)
        let margin = preferences.margin * scale
        let gap = preferences.gap * scale
        let contentWidth = max(1,size.width-2*margin)
        let leading = TwinSnapCore.Geometry.fit(unit:CGRect(x:0,y:0,width:split,height:1),
                                                in:screen,gap:gap,margin:margin)
        let trailing = TwinSnapCore.Geometry.fit(unit:CGRect(x:split,y:0,width:1-split,height:1),
                                                 in:screen,gap:gap,margin:margin)
        let dividerX = (leading.maxX + trailing.minX)/2
        let handleLength = min(preferences.handleHeight * scale, max(12,leading.height-8))
        let handleWidth = (preferences.handleWidth-4) * scale

        return ZStack(alignment:.topLeading) {
            RoundedRectangle(cornerRadius:10)
                .fill(colorScheme == .dark ? Color(nsColor:.underPageBackgroundColor) : Color(red:0.86,green:0.89,blue:0.94))

            sampleWindow(leading)
            sampleWindow(trailing)
            RoundedRectangle(cornerRadius:5)
                .fill(accent.opacity(preferences.previewOpacity))
                .overlay { RoundedRectangle(cornerRadius:5).strokeBorder(accent,lineWidth:1) }
                .frame(width:trailing.width,height:trailing.height)
                .position(x:trailing.midX,y:trailing.midY)
                .allowsHitTesting(false)

            grip(width:handleWidth,length:handleLength)
                .frame(width:max(32,handleWidth),height:max(32,handleLength))
                .contentShape(Rectangle())
                .position(x:dividerX,y:screen.midY)
                .onHover { hovered = $0 }
                .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("appearancePreview"))
                    .onChanged { value in
                        if dragStart == nil { dragStart = split }
                        guard let dragStart else { return }
                        split = clamped(dragStart + value.translation.width/contentWidth)
                    }
                    .onEnded { _ in dragStart = nil })
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(L10n.text("미리보기 분할 비율"))
                .accessibilityValue(ratioLabel)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: split = clamped(split + 0.05)
                    case .decrement: split = clamped(split - 0.05)
                    @unknown default: break
                    }
                }

            Text(ratioLabel)
                .font(.system(size:13,weight:.medium).monospacedDigit())
                .padding(.horizontal,6).padding(.vertical,2)
                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:4))
                .position(x:screen.midX,y:screen.maxY-15)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .coordinateSpace(name:"appearancePreview")
        .clipShape(RoundedRectangle(cornerRadius:9))
        .overlay { RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.13),lineWidth:1).allowsHitTesting(false) }
    }

    private var ratioLabel: String {
        let left = Int((split*100).rounded())
        return "\(left) : \(100-left)"
    }

    private func clamped(_ value:Double) -> Double { min(0.72,max(0.28,value)) }

    private func sampleWindow(_ frame: CGRect) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:3) {
                ForEach([Color.red,.yellow,.green],id:\.self) { color in
                    Circle().fill(color.opacity(0.8)).frame(width:4,height:4)
                }
            }
            .padding(.leading,5).frame(maxWidth:.infinity,minHeight:13,maxHeight:13,alignment:.leading)
            .background(.primary.opacity(0.04))
            Divider()
            Spacer(minLength:0)
        }
        .frame(width:frame.width,height:frame.height)
        .background(Color(nsColor:.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius:5))
        .overlay { RoundedRectangle(cornerRadius:5).strokeBorder(.primary.opacity(0.15),lineWidth:1) }
        .position(x:frame.midX,y:frame.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func grip(width:CGFloat,length:CGFloat) -> some View {
        let active = hovered || dragStart != nil
        let neutral = Color(red:0.30,green:0.33,blue:0.38)
        return Capsule()
            .fill(active ? accent : neutral.opacity(0.88))
            .frame(width:width,height:length)
            .overlay { Capsule().strokeBorder(.white.opacity(0.44),lineWidth:0.5) }
            .overlay {
                VStack(spacing:1.3) {
                    ForEach(0..<3) { _ in
                        Circle().fill(active ? Color(nsColor:preferences.accentForeground) : .white)
                            .frame(width:1.5,height:1.5)
                    }
                }
            }
    }
}

import AppKit
import QuartzCore

/// One compact activity-only body, drawn inside the physical island's black
/// silhouette. No second card, title bar, settings grid or persistent glass.
@MainActor
final class IslandPeekContentView: NSView {
    private final class ControlButton:NSButton {
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    }
    private let rings=SpatialDockResourceRingsView(frame:.zero)
    private let controls=ControlButton()
    private var player:SpatialDockMediaPill?
    var onOpenControls:(()->Void)?
    var onMediaCommand:((SpatialMediaTrack,SpatialMediaCommand)->Void)?
    var onOpenPlayer:(()->Bool)?
    private var displayedTrack:SpatialMediaTrack?

    override init(frame:NSRect) {
        super.init(frame:frame)
        appearance=NSAppearance(named:.darkAqua)
        wantsLayer=true
        controls.isBordered=false
        controls.image=NSImage(systemSymbolName:"slider.horizontal.3",accessibilityDescription:L("打开控制中心","Open Control Center"))?.withSymbolConfiguration(.init(pointSize:14,weight:.medium))
        controls.contentTintColor = .white
        controls.imagePosition = .imageOnly
        controls.target=self; controls.action=#selector(openControls)
        controls.setAccessibilityLabel(L("打开控制中心","Open Control Center"))
        controls.toolTip=L("打开控制中心","Open Control Center")
        addSubview(rings);addSubview(controls)
    }
    required init?(coder:NSCoder) { nil }
    func update(track:SpatialMediaTrack?,usage:SpatialDockResourceUsage) {
        displayedTrack=track
        rings.isHidden=track != nil;controls.isHidden=track != nil
        if let track {
            if player == nil {
                let p=SpatialDockMediaPill(frame:.zero,presentation:.island)
                p.onCommand={ [weak self] track,command in self?.onMediaCommand?(track,command) }
                p.onOpen={ [weak self] in self?.onOpenPlayer?() ?? false }
                addSubview(p);player=p
            }
            player?.apply(track,expanded:true,pinned:true)
        } else {
            player?.releaseResources();player=nil
            rings.apply(usage,expanded:true)
            rings.refreshAppearance(dark:true,solid:false)
            rings.setAccessibilityElement(true)
            rings.setAccessibilityLabel(usage.accessibilitySummary)
        }
        needsLayout=true
        layoutSubtreeIfNeeded()
    }
    override func layout() {
        super.layout()
        let w=bounds.width
        if let player {
            // The black silhouette provides the only background.
            player.frame=CGRect(x:5,y:2,width:max(1,w-10),height:max(1,bounds.height-4))
        } else {
            rings.frame=CGRect(x:12,y:max(0,(bounds.height-44)/2),width:max(1,w-64),height:44)
            controls.frame=CGRect(x:w-43,y:max(0,(bounds.height-32)/2),width:32,height:32)
        }
    }
    @objc private func openControls(){onOpenControls?()}
    func releaseMedia() {
        player?.releaseResources();player=nil;displayedTrack=nil
        onOpenControls=nil;onMediaCommand=nil;onOpenPlayer=nil
    }
}

import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SpatialDockFolderItem: Sendable {
    let url: URL
    let title: String
    let added: Date
    let modified: Date
    let created: Date
    let kind: String
    let isImage: Bool
}

/// Only direct children of explicitly pinned folders. No recursion into app
/// bundles, no periodic scans, no reading file contents except the at-most
/// three locally displayed image thumbnails. The system Applications folder
/// is the Finder union of the writable and read-only application locations.
enum SpatialDockFolderContents {
    static func items(at url: URL, style: SpatialDockFolderStyle,
                      limit: Int = 120, budget: TimeInterval = 0.35) -> [SpatialDockFolderItem] {
        let roots = url.standardizedFileURL.path == "/Applications"
            ? [url, URL(fileURLWithPath:"/System/Applications",isDirectory:true)] : [url]
        let keys: [URLResourceKey] = [.localizedNameKey,.nameKey,.addedToDirectoryDateKey,
                                    .contentModificationDateKey,.creationDateKey,.contentTypeKey,
                                    .isSymbolicLinkKey,.isHiddenKey,.isRegularFileKey]
        let stop = ProcessInfo.processInfo.systemUptime + budget
        var items: [SpatialDockFolderItem] = []
        var seen = Set<String>()
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles,.skipsSubdirectoryDescendants,.skipsPackageDescendants]) else { continue }
            for case let child as URL in enumerator {
                guard items.count < 2048, ProcessInfo.processInfo.systemUptime < stop else { break }
                guard let v = try? child.resourceValues(forKeys: Set(keys)), v.isHidden != true else { continue }
                guard seen.insert(child.lastPathComponent).inserted else { continue }
                let title = v.localizedName ?? FileManager.default.displayName(atPath:child.path)
                items.append(SpatialDockFolderItem(url:child,title:title,added:v.addedToDirectoryDate ?? v.creationDate ?? .distantPast,
                    modified:v.contentModificationDate ?? .distantPast,created:v.creationDate ?? .distantPast,
                    kind:v.contentType?.identifier ?? "",isImage:v.isSymbolicLink != true && v.isRegularFile == true && v.contentType?.conforms(to:.image) == true))
            }
        }
        items.sort { a,b in
            switch style.sort {
            case .dateAdded: if a.added != b.added { return a.added > b.added }
            case .dateModified: if a.modified != b.modified { return a.modified > b.modified }
            case .dateCreated: if a.created != b.created { return a.created > b.created }
            case .kind: if a.kind != b.kind { return a.kind < b.kind }
            case .name: break
            }
            let cmp=a.title.localizedStandardCompare(b.title)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return a.url.path < b.url.path
        }
        return Array(items.prefix(max(0,limit)))
    }

    static func imageThumbnail(_ item: SpatialDockFolderItem) -> CGImage? {
        guard item.isImage,
              let values = try? item.url.resourceValues(forKeys:[.fileSizeKey,.volumeIsLocalKey,.isUbiquitousItemKey]),
              values.volumeIsLocal != false, values.isUbiquitousItem != true,
              let size = values.fileSize, size > 0, size <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithURL(item.url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:256,
            kCGImageSourceShouldCacheImmediately:true
        ] as CFDictionary)
    }
}

enum SpatialDockStackRaster {
    /// Native-like stacked file icons, back-to-front, using the system's actual
    /// icons and bounded image thumbnails rather than drawing a fake folder.
    @MainActor
    static func compose(_ images: [(CGImage, Bool)]) -> CGImage? {
        guard !images.isEmpty, let space = CGColorSpace(name:CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:1024,
                                  space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let content = Array(images.prefix(3))
        for (index, pair) in content.enumerated().reversed() {
            let (image, thumbnail)=pair
            let side: CGFloat = 204 - CGFloat(index)*12
            let y: CGFloat = 12 + CGFloat(index)*20
            let box = CGRect(x:(256-side)/2,y:y,width:side,height:side)
            let scale=min(box.width/CGFloat(image.width),box.height/CGFloat(image.height))
            let size=CGSize(width:CGFloat(image.width)*scale,height:CGFloat(image.height)*scale)
            let rect=CGRect(x:box.midX-size.width/2,y:box.midY-size.height/2,width:size.width,height:size.height)
            ctx.saveGState()
            ctx.setShadow(offset:CGSize(width:0,height:-3),blur:5,color:NSColor.black.withAlphaComponent(0.32).cgColor)
            if thumbnail {
                let frame=rect.insetBy(dx:-3,dy:-3)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.addPath(CGPath(roundedRect:frame,cornerWidth:5,cornerHeight:5,transform:nil));ctx.fillPath()
                ctx.setShadow(offset:.zero,blur:0,color:nil)
                ctx.addPath(CGPath(roundedRect:rect,cornerWidth:3,cornerHeight:3,transform:nil));ctx.clip()
            }
            ctx.draw(image,in:rect)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}

@MainActor
final class SpatialDockFolderStacks {
    private struct State {
        let pin: SpatialDockPin
        var items: [SpatialDockFolderItem]?
        var image: CGImage?
        var artwork: [URL:CGImage] = [:]
        var pending = false
        var dirty = false
        var generation = UUID()
    }
    private var states:[String:State] = [:]
    private var watchers:[String:[DirectoryWatcher]] = [:]
    private let queue:OperationQueue = {
        let q=OperationQueue();q.name="com.local.FinderX.dock.folderStacks";q.qualityOfService = .utility;q.maxConcurrentOperationCount=2;return q
    }()
    var didChange: (() -> Void)?

    func sync(pins:[SpatialDockPin]) {
        let eligible=Array(pins.filter { $0.kind == .folder }.prefix(12))
        let paths=Set(eligible.map(\.path))
        for path in Array(states.keys) where !paths.contains(path) {
            states.removeValue(forKey:path);watchers.removeValue(forKey:path)
        }
        for pin in eligible {
            if let old=states[pin.path], old.pin == pin { continue }
            watchers.removeValue(forKey:pin.path)
            states[pin.path]=State(pin:pin)
            watch(pin);refresh(path:pin.path)
        }
    }

    private func watch(_ pin:SpatialDockPin) {
        let roots=pin.path == "/Applications" ? [pin.url,URL(fileURLWithPath:"/System/Applications")] : [pin.url]
        watchers[pin.path]=roots.map { root in
            DirectoryWatcher(url:root,debounce:0.5) { [weak self] in
                Task { @MainActor [weak self] in self?.refresh(path:pin.path) }
            }
        }
    }

    private func refresh(path:String) {
        guard var state=states[path] else { return }
        if state.pending {state.dirty=true;states[path]=state;return}
        state.pending=true;state.dirty=false;states[path]=state
        let pin=state.pin, generation=state.generation
        queue.addOperation { [weak self] in
            let values=SpatialDockFolderContents.items(at:pin.url,style:pin.folderStyle ?? SpatialDockFolderStyle())
            let photos=Array(values.prefix(3)).map(SpatialDockFolderContents.imageThumbnail)
            DispatchQueue.main.async { [weak self] in
                guard let self,var state=self.states[path],state.generation==generation else{return}
                let images=Array(values.prefix(3)).enumerated().compactMap { i,item -> (CGImage,Bool)? in
                    if let image=photos[i] {return (image,true)}
                    return SpatialDockIconRaster.image(FileIconCache.shared.icon(forPath:item.url.path,pointSize:64)).map{($0,false)}
                }
                state.items=values;state.image=SpatialDockStackRaster.compose(images);state.pending=false
                state.artwork=Dictionary(uniqueKeysWithValues:zip(values.prefix(3),photos).compactMap { item,photo in photo.map { (item.url,$0) } })
                let dirty=state.dirty;self.states[path]=state
                self.didChange?()
                if dirty {self.refresh(path:path)}
            }
        }
    }

    func preview(_ pin:SpatialDockPin)->CGImage? { states[pin.path]?.image }
    func items(_ pin:SpatialDockPin)->[SpatialDockFolderItem]? { states[pin.path]?.items }
    func artwork(_ item:SpatialDockFolderItem, in pin:SpatialDockPin)->NSImage? {
        guard let cg=states[pin.path]?.artwork[item.url] else{return nil}
        let scale=min(44/CGFloat(cg.width),44/CGFloat(cg.height))
        return NSImage(cgImage:cg,size:NSSize(width:CGFloat(cg.width)*scale,height:CGFloat(cg.height)*scale))
    }

    func stop() {queue.cancelAllOperations();states.removeAll();watchers.removeAll()}
}

@MainActor
enum SpatialDockFolderActions {
    static func open(_ url:URL) {
        if let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey]),
           values.isDirectory == true,values.isPackage != true,let delegate=AppDelegate.shared {
            delegate.openSpatialDockDirectory(url)
        } else if !NSWorkspace.shared.open(url) { NSSound.beep() }
    }
}

/// AppKit's native transient popover for the grid presentation. A bounded
/// scrollable set of actual system icons, anchored to the clicked stack.
@MainActor
final class SpatialDockFolderGrid: NSObject, NSPopoverDelegate {
    private let popover=NSPopover()
    private var onClose:(()->Void)?
    var isPresented:Bool { popover.isShown }

    func present(pin:SpatialDockPin,items:[SpatialDockFolderItem],from view:NSView,anchor:NSRect,
                 artwork: (SpatialDockFolderItem)->NSImage?, onClose:@escaping ()->Void) {
        guard let window=view.window, window.isVisible else{return}
        self.onClose=onClose
        let count=min(items.count,48)
        let available=window.screen?.visibleFrame.width ?? 640
        let columns=max(1,min(5,Int((available-40)/86)))
        let width=CGFloat(columns)*86+24
        let rows=max(1,(count+columns-1)/columns)
        let gridHeight=min(420,CGFloat(rows)*84)
        let controller=NSViewController()
        let content=NSView(frame:NSRect(x:0,y:0,width:width,height:gridHeight+56))
        controller.view=content
        let scroll=NSScrollView(frame:NSRect(x:10,y:42,width:width-20,height:gridHeight))
        scroll.drawsBackground=false;scroll.hasVerticalScroller=rows*84>420;scroll.autohidesScrollers=true
        let grid=NSView(frame:NSRect(x:0,y:0,width:width-20,height:CGFloat(rows)*84))
        scroll.documentView=grid
        content.addSubview(scroll)
        scroll.contentView.scroll(to:NSPoint(x:0,y:max(0,grid.frame.height-scroll.contentView.bounds.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
        for (i,item) in items.prefix(count).enumerated() {
            let x=CGFloat(i%columns)*86
            let y=CGFloat(rows-1-i/columns)*84
            let button=SpatialDockFolderGridButton(title:item.title, frame:NSRect(x:x,y:y,width:86,height:84)) { [weak self] in
                self?.close()
                SpatialDockFolderActions.open(item.url)
            }
            button.image=artwork(item) ?? FileIconCache.shared.asyncIcon(forPath:item.url.path,pointSize:44) { [weak button] in
                button?.image=FileIconCache.shared.icon(forPath:item.url.path,pointSize:44)
            }
            grid.addSubview(button)
        }
        let footer=SpatialDockFolderGridButton(title:L("打开文件夹","Open Folder"),frame:NSRect(x:8,y:7,width:width-16,height:28)) { [weak self] in
            self?.close(); SpatialDockFolderActions.open(pin.url)
        }
        footer.imagePosition = .noImage;footer.font = .systemFont(ofSize:13,weight:.medium)
        content.addSubview(footer)
        popover.contentViewController=controller
        popover.contentSize=content.frame.size
        popover.behavior = .transient
        popover.animates = !FinderMotion.shouldReduceMotion
        popover.delegate=self
        popover.show(relativeTo:anchor,of:view,preferredEdge:.maxY)
    }
    func close() {
        // Programmatic close (item selection, desktop change, owner teardown)
        // must release synchronously even for a non-key parent panel.
        popover.animates=false
        popover.close()
        if popover.isShown {popover.performClose(nil)}
        finish()
    }
    func popoverDidClose(_ notification:Notification) { finish() }
    private func finish() {
        let callback=onClose;onClose=nil
        popover.contentViewController=nil
        callback?()
    }
}

@MainActor
private final class SpatialDockFolderGridButton:NSButton {
    private var handler:(()->Void)?
    init(title:String,frame:NSRect,handler:@escaping ()->Void) {
        self.handler=handler
        super.init(frame:frame)
        self.title=title
        isBordered=false;imagePosition = .imageAbove;imageScaling = .scaleProportionallyDown
        font = .systemFont(ofSize:10,weight:.medium);lineBreakMode = .byTruncatingMiddle
        toolTip=title
        target=self;action=#selector(invoke)
    }
    required init?(coder:NSCoder){nil}
    @objc private func invoke(){handler?()}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
}

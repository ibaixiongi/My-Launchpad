import AppKit
import SharedCore

@MainActor
final class PagedGridCollectionViewLayout: NSCollectionViewLayout {
    var settings: LaunchpadSettings {
        didSet {
            if settings != oldValue {
                invalidateLayout()
            }
        }
    }

    private let calculator: GridPresentationCalculator
    private var cachedAttributes: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    private(set) var presentationMetrics: GridPresentationMetrics?

    init(
        settings: LaunchpadSettings,
        calculator: GridPresentationCalculator = GridPresentationCalculator()
    ) {
        self.settings = settings
        self.calculator = calculator
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }

        cachedAttributes.removeAll(keepingCapacity: true)
        do {
            let viewportSize = effectiveViewportSize(for: collectionView)
            let metrics = try calculator.metrics(
                settings: settings,
                viewportSize: viewportSize
            )
            presentationMetrics = metrics
            let itemCount = collectionView.numberOfItems(inSection: 0)
            for item in 0..<min(itemCount, metrics.capacity) {
                let indexPath = IndexPath(item: item, section: 0)
                guard let frame = metrics.frame(
                    forSlotIndex: item,
                    in: viewportSize,
                    flipped: collectionView.isFlipped
                ) else { continue }
                let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
                attributes.frame = frame
                cachedAttributes[indexPath] = attributes
            }
        } catch {
            presentationMetrics = nil
        }
    }

    override var collectionViewContentSize: NSSize {
        guard let collectionView else { return .zero }
        return effectiveViewportSize(for: collectionView)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        cachedAttributes.values.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        cachedAttributes[indexPath]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        collectionView?.bounds.size != newBounds.size
    }

    private func effectiveViewportSize(for collectionView: NSCollectionView) -> NSSize {
        let clippedSize = collectionView.enclosingScrollView?.contentView.bounds.size ?? .zero
        if clippedSize.width > 0, clippedSize.height > 0 {
            return clippedSize
        }
        return collectionView.bounds.size
    }
}

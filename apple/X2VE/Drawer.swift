import SwiftUI
import UIKit

/// Sidebar drawer. Opening and closing only changes layer translation and opacity; it never touches SwiftUI views or recomputes corners and shadows per frame.
/// Both sides are passed in once at creation and then observe AppModel themselves; do not make them depend on values from the parent.
struct Drawer<Sidebar: View, Content: View>: UIViewControllerRepresentable {
    @Binding var isOpen: Bool
    /// Turn off the edge gesture on detail screens, leaving it to the system back swipe.
    var panEnabled = true
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIViewController(context: Context) -> DrawerContainerController<Sidebar, Content> {
        let controller = DrawerContainerController(
            sidebar: sidebar,
            content: content,
            initialOpen: isOpen
        )
        controller.onOpenChanged = { open in
            if isOpen != open {
                isOpen = open
            }
        }
        controller.applyAppearance(isDark: scheme == .dark, reduceMotion: reduceMotion)
        return controller
    }

    func updateUIViewController(_ uiViewController: DrawerContainerController<Sidebar, Content>, context: Context) {
        uiViewController.onOpenChanged = { open in
            if isOpen != open {
                isOpen = open
            }
        }
        uiViewController.applyAppearance(isDark: scheme == .dark, reduceMotion: reduceMotion)
        uiViewController.panEnabled = panEnabled
        uiViewController.setOpen(isOpen, animated: true)
    }
}

@MainActor
final class DrawerContainerController<Sidebar: View, Content: View>: UIViewController, UIGestureRecognizerDelegate {
    private let sidebarHost: UIHostingController<Sidebar>
    private let contentHost: UIHostingController<Content>
    private let sidebarContainer = UIView()
    private let contentShadowView = UIView()
    private let shadowImageView = UIImageView()
    private let contentCardView = UIView()
    private let contentDimView = UIView()
    private lazy var panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    private lazy var tapCloseGesture = UITapGestureRecognizer(target: self, action: #selector(handleTapClose))

    private var animator: UIViewPropertyAnimator?
    private var targetOpen: Bool
    private var currentOffset: CGFloat = 0
    private var dragStartOffset: CGFloat = 0
    private var isDragging = false
    private var isDark = false
    private var reduceMotion = false
    private var isCardRounded = false
    private var frameRateLink: CADisplayLink?
    private let cornerRadius: CGFloat = 42
    private var lastLayoutSize: CGSize = .zero

    var onOpenChanged: ((Bool) -> Void)?
    var panEnabled = true

    private var drawerWidth: CGFloat {
        let w = view.bounds.width
        guard w > 0 else { return 300 }
        return min(316, max(268, round(w * 0.78)))
    }

    init(sidebar: Sidebar, content: Content, initialOpen: Bool) {
        self.sidebarHost = UIHostingController(rootView: sidebar)
        self.contentHost = UIHostingController(rootView: content)
        self.targetOpen = initialOpen
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()

        sidebarContainer.backgroundColor = .clear
        sidebarContainer.accessibilityElementsHidden = true
        view.addSubview(sidebarContainer)

        addChild(sidebarHost)
        sidebarHost.view.backgroundColor = .clear
        sidebarContainer.addSubview(sidebarHost.view)
        sidebarHost.didMove(toParent: self)

        contentShadowView.backgroundColor = .clear
        view.addSubview(contentShadowView)

        shadowImageView.alpha = 0
        contentShadowView.addSubview(shadowImageView)

        contentCardView.backgroundColor = .clear
        contentCardView.layer.cornerCurve = .continuous
        contentShadowView.addSubview(contentCardView)

        addChild(contentHost)
        contentHost.view.backgroundColor = .clear
        contentCardView.addSubview(contentHost.view)
        contentHost.didMove(toParent: self)

        contentDimView.alpha = 0
        contentDimView.isUserInteractionEnabled = false
        contentDimView.addGestureRecognizer(tapCloseGesture)
        contentCardView.addSubview(contentDimView)

        panGesture.delegate = self
        panGesture.maximumNumberOfTouches = 1
        view.addGestureRecognizer(panGesture)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        if bounds.size != lastLayoutSize {
            lastLayoutSize = bounds.size
            let dw = drawerWidth

            // Reset the transform before changing the frame, otherwise the size comes out wrong.
            sidebarContainer.transform = .identity
            sidebarContainer.frame = CGRect(x: 0, y: 0, width: dw, height: bounds.height)
            sidebarHost.view.frame = sidebarContainer.bounds

            contentShadowView.transform = .identity
            contentShadowView.frame = bounds
            let margin = DrawerShadow.margin
            shadowImageView.frame = CGRect(x: -margin, y: -margin, width: margin + cornerRadius, height: bounds.height + margin * 2)
            contentCardView.frame = bounds
            contentHost.view.frame = bounds
            contentDimView.frame = bounds

            if !isDragging && animator == nil {
                currentOffset = targetOpen ? dw : 0
                setCardRounded(targetOpen)
                applyVisualState(offset: currentOffset)
            }
        }
    }

    func applyAppearance(isDark: Bool, reduceMotion: Bool) {
        guard shadowImageView.image == nil || self.isDark != isDark || self.reduceMotion != reduceMotion else { return }
        self.isDark = isDark
        self.reduceMotion = reduceMotion
        view.backgroundColor = isDark
            ? UIColor(white: 0.118, alpha: 1) // #1E1E1E
            : UIColor(white: 0.969, alpha: 1) // #F7F7F7
        shadowImageView.image = DrawerShadow.image(cornerRadius: cornerRadius, opacity: isDark ? 0.44 : 0.11)
        contentDimView.backgroundColor = isDark
            ? UIColor(white: 0.078, alpha: 0.46)
            : UIColor(white: 0.992, alpha: 0.42)
        if !isDragging && animator == nil {
            applyVisualState(offset: currentOffset)
        }
    }

    func setOpen(_ open: Bool, animated: Bool) {
        guard open != targetOpen else { return }
        targetOpen = open
        guard !isDragging else { return }
        animate(toOpen: open, velocityX: 0, animated: animated && !reduceMotion)
        if animated { Haptics.light() }
    }

    /// Corners switch only once before moving and once after fully closing. When closed, the screen's own corners hide the switch.
    private func setCardRounded(_ rounded: Bool) {
        guard isCardRounded != rounded else { return }
        isCardRounded = rounded
        sidebarContainer.accessibilityElementsHidden = !rounded  // Off screen, so VoiceOver must skip it
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentCardView.layer.cornerRadius = rounded ? cornerRadius : 0
        contentCardView.layer.masksToBounds = rounded
        CATransaction.commit()
    }

    /// Request 120Hz while moving and release it when stopped to save power. Requires CADisableMinimumFrameDurationOnPhone in Info.plist.
    private func holdHighFrameRate(_ hold: Bool) {
        if hold, frameRateLink == nil {
            let link = CADisplayLink(target: DrawerFrameTick.shared, selector: #selector(DrawerFrameTick.tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            frameRateLink = link
        } else if !hold {
            frameRateLink?.invalidate()
            frameRateLink = nil
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func applyVisualState(offset: CGFloat) {
        let dw = drawerWidth
        let p = max(0, min(1, offset / max(dw, 1)))

        contentShadowView.transform = CGAffineTransform(translationX: offset, y: 0)
        shadowImageView.alpha = p
        contentDimView.alpha = p
        contentDimView.isUserInteractionEnabled = p > 0.5
        contentHost.view.isUserInteractionEnabled = p < 0.05

        if reduceMotion {
            sidebarContainer.transform = .identity
        } else {
            // Translate without scaling: scaling resamples text and glass buttons every frame.
            sidebarContainer.transform = CGAffineTransform(translationX: -26 * (1 - p), y: 0)
        }
        sidebarContainer.isUserInteractionEnabled = p > 0.1
    }

    private func captureCurrentPresentationOffset() -> CGFloat {
        // With no animation running, trust the finger position; the layer's presentation value lags one frame and would jump back on release.
        guard let anim = animator else { return currentOffset }
        let offset = contentShadowView.layer.presentation()?.affineTransform().tx ?? currentOffset
        anim.stopAnimation(true)
        animator = nil
        return offset
    }

    private func animate(toOpen open: Bool, velocityX: CGFloat, animated: Bool) {
        let dw = drawerWidth
        let targetX: CGFloat = open ? dw : 0
        if open {
            dismissKeyboard()
        }

        let startX = captureCurrentPresentationOffset()
        currentOffset = startX
        if open || startX > 0 { setCardRounded(true) }
        applyVisualState(offset: startX)

        if !animated {
            currentOffset = targetX
            applyVisualState(offset: targetX)
            setCardRounded(open)
            holdHighFrameRate(false)
            return
        }
        holdHighFrameRate(true)

        let distance = max(1, abs(targetX - startX))
        let directionalVel = (targetX >= startX ? velocityX : -velocityX) / distance
        let clampedVel = max(-10, min(14, directionalVel))

        let timing = UISpringTimingParameters(
            mass: 1.0,
            stiffness: 320,
            damping: 35.8,
            initialVelocity: CGVector(dx: clampedVel, dy: 0)
        )
        let anim = UIViewPropertyAnimator(duration: 0, timingParameters: timing)
        anim.addAnimations { [weak self] in
            self?.currentOffset = targetX
            self?.applyVisualState(offset: targetX)
        }
        anim.addCompletion { [weak self] position in
            guard let self else { return }
            if position == .end {
                self.currentOffset = targetX
                self.applyVisualState(offset: targetX)
            }
            if self.animator === anim {
                self.animator = nil
                self.setCardRounded(open)
                self.holdHighFrameRate(false)
            }
        }
        animator = anim
        anim.startAnimation()
    }

    @objc private func handleTapClose() {
        guard targetOpen else { return }
        targetOpen = false
        animate(toOpen: false, velocityX: 0, animated: !reduceMotion)
        Haptics.light()
        onOpenChanged?(false)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let dw = drawerWidth
        switch gesture.state {
        case .began:
            isDragging = true
            // The finger has already moved a little before the gesture is recognized; restart from here to avoid an initial jump.
            gesture.setTranslation(.zero, in: view)
            dragStartOffset = captureCurrentPresentationOffset()
            currentOffset = dragStartOffset
            setCardRounded(true)
            applyVisualState(offset: currentOffset)
            holdHighFrameRate(true)
            Haptics.prepare()
            if dragStartOffset < 4 {
                dismissKeyboard()
            }
        case .changed:
            let tx = gesture.translation(in: view).x
            let raw = dragStartOffset + tx
            let clamped: CGFloat
            if raw < 0 {
                clamped = 0
            } else if raw > dw {
                // Rubber-band resistance when pulled too far
                let extra = raw - dw
                clamped = dw + (extra * 0.22) / (1 + extra / 160)
            } else {
                clamped = raw
            }
            currentOffset = clamped
            applyVisualState(offset: clamped)
        case .ended, .cancelled, .failed:
            isDragging = false
            let velX = gesture.velocity(in: view).x
            let projected = currentOffset + velX * 0.16
            let shouldOpen: Bool
            if abs(velX) > 480 {
                shouldOpen = velX > 0
            } else {
                shouldOpen = projected > dw * 0.42
            }
            let changed = shouldOpen != targetOpen
            targetOpen = shouldOpen
            animate(toOpen: shouldOpen, velocityX: velX, animated: !reduceMotion)
            if changed { Haptics.light() }
            onOpenChanged?(shouldOpen)
        default:
            break
        }
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture else { return true }
        guard panEnabled || targetOpen else { return false }
        let vel = panGesture.velocity(in: view)
        guard abs(vel.x) > abs(vel.y) * 1.15 else { return false }

        let loc = panGesture.location(in: view)
        let currentX = contentShadowView.layer.presentation()?.affineTransform().tx ?? currentOffset
        if targetOpen || currentX > 12 {
            // Open: swipe left anywhere to close, or drag the exposed card.
            return vel.x < 0 || loc.x >= currentX - 8
        } else {
            // Closed: only the left edge counts, so code and tables can still scroll sideways.
            return loc.x < 44 && vel.x > 0
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

private final class DrawerFrameTick: NSObject {
    static let shared = DrawerFrameTick()
    @objc func tick() {}
}

/// Shadow left of the card, pre-rendered as a vertically stretchable image so moving needs no live blur.
@MainActor
private enum DrawerShadow {
    static let margin: CGFloat = 60

    static func image(cornerRadius: CGFloat, opacity: CGFloat) -> UIImage {
        let cap = margin + cornerRadius
        let size = CGSize(width: cap, height: cap * 2 + 1)
        let card = UIBezierPath(roundedRect: CGRect(x: margin, y: margin, width: 400, height: size.height - margin * 2),
                                cornerRadius: cornerRadius)
        return UIGraphicsImageRenderer(size: size).image { context in
            // Draw the card off canvas and let only its shadow land here, otherwise a dark line shows along the rounded corners.
            let away: CGFloat = 2000
            context.cgContext.setShadow(offset: CGSize(width: away - 4, height: 0), blur: 52,
                                        color: UIColor.black.withAlphaComponent(opacity).cgColor)
            card.apply(CGAffineTransform(translationX: -away, y: 0))
            UIColor.black.setFill()
            card.fill()
        }
        .resizableImage(withCapInsets: UIEdgeInsets(top: cap, left: 0, bottom: cap, right: 0), resizingMode: .stretch)
    }
}

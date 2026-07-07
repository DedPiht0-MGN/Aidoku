//
//  ReaderParallelTextViewController.swift
//  Aidoku
//
//  Side-by-side reader for translated text chapters: two panes (original and
//  translation) that scroll synchronously. Panes sit next to each other in
//  landscape/wide layouts and stack vertically on narrow (portrait) screens.
//

import AidokuRunner
import SwiftUI
import UIKit

class ReaderParallelTextViewController: BaseObservingViewController {
    let viewModel: ReaderTextViewModel
    weak var delegate: (any ReaderHoldingDelegate)?
    var readingMode: ReadingMode = .ltr

    private var chapter: AidokuRunner.Chapter?
    private var originalText: String?
    private var translatedText: String?

    private var estimatedPageCount = 1
    private var hasReachedEnd = false
    private var isSyncingScroll = false
    private var isRestoringPosition = false
    private var lastReportedPage = 0

    // MARK: - Views

    private let containerStackView = UIStackView()
    private let originalScrollView = UIScrollView()
    private let translatedScrollView = UIScrollView()
    private var originalHost: UIHostingController<ParallelPane>?
    private var translatedHost: UIHostingController<ParallelPane>?

    init(source: AidokuRunner.Source?, manga: AidokuRunner.Manga) {
        self.viewModel = .init(source: source, manga: manga)
        super.init()
    }

    private var sourceId: String {
        viewModel.source?.key ?? viewModel.manga.sourceKey
    }

    private var chapterID: TranslationChapterID? {
        chapter.map {
            TranslationChapterID(sourceKey: sourceId, mangaKey: viewModel.manga.key, chapterKey: $0.key)
        }
    }

    private var currentFontFamily: String {
        UserDefaults.standard.string(forKey: "Reader.textFontFamily") ?? "System"
    }
    private var currentFontSize: Double {
        UserDefaults.standard.object(forKey: "Reader.textFontSize") as? Double ?? 18
    }
    private var currentLineSpacing: Double {
        UserDefaults.standard.object(forKey: "Reader.textLineSpacing") as? Double ?? 8
    }

    // MARK: - Pane Content

    struct ParallelPane: View {
        let title: String
        let text: String?
        let placeholder: String
        let fontFamily: String
        let fontSize: Double
        let lineSpacing: Double

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption2.smallCaps().weight(.medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                if let text {
                    MarkdownView(
                        text,
                        fontFamily: fontFamily,
                        fontSize: fontSize,
                        lineSpacing: lineSpacing,
                        horizontalPadding: 16,
                        verticalPadding: 8
                    )
                } else {
                    Text(placeholder)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .padding(16)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .ignoresSafeArea()
        }
    }

    // MARK: - Configure

    override func configure() {
        view.backgroundColor = .separator

        containerStackView.axis = view.bounds.width >= view.bounds.height ? .horizontal : .vertical
        containerStackView.distribution = .fillEqually
        containerStackView.spacing = 1 / UIScreen.main.scale
        containerStackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containerStackView)

        for scrollView in [originalScrollView, translatedScrollView] {
            scrollView.backgroundColor = .systemBackground
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.alwaysBounceVertical = true
            scrollView.delegate = self
            containerStackView.addArrangedSubview(scrollView)
        }

        rebuildPanes()
    }

    override func constrain() {
        NSLayoutConstraint.activate([
            containerStackView.topAnchor.constraint(equalTo: view.topAnchor),
            containerStackView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            containerStackView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            containerStackView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func observe() {
        for key in [
            "Reader.textFontFamily", "Reader.textFontSize",
            "Reader.textLineSpacing", "Reader.textHorizontalPadding"
        ] {
            addObserver(forName: key) { [weak self] _ in
                self?.refreshPreservingPosition()
            }
        }
        addObserver(forName: Notification.Name.translationFinished.rawValue) { [weak self] notification in
            guard
                let self,
                let id = notification.object as? TranslationChapterID,
                id == self.chapterID
            else { return }
            self.reloadTranslation()
        }
        addObserver(forName: Notification.Name.translationConfigChanged.rawValue) { [weak self] _ in
            self?.reloadTranslation()
        }
    }

    // MARK: - Layout

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let insets = UIEdgeInsets(top: view.safeAreaInsets.top, left: 0, bottom: view.safeAreaInsets.bottom, right: 0)
        for scrollView in [originalScrollView, translatedScrollView] {
            scrollView.contentInset = insets
            scrollView.verticalScrollIndicatorInsets = insets
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        originalHost?.view.invalidateIntrinsicContentSize()
        translatedHost?.view.invalidateIntrinsicContentSize()
        updateEstimatedPageCount()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let fraction = scrollFraction(of: originalScrollView)
        coordinator.animate { _ in
            self.containerStackView.axis = size.width >= size.height ? .horizontal : .vertical
            self.view.layoutIfNeeded()
            self.setScrollFraction(fraction, on: self.originalScrollView)
            self.setScrollFraction(fraction, on: self.translatedScrollView)
        }
    }

    // MARK: - Panes

    private func makePane(title: String, text: String?, placeholder: String) -> UIHostingController<ParallelPane> {
        let hc = HostingController(
            rootView: ParallelPane(
                title: title,
                text: text,
                placeholder: placeholder,
                fontFamily: currentFontFamily,
                fontSize: currentFontSize,
                lineSpacing: currentLineSpacing
            )
        )
        if #available(iOS 16.0, *) {
            hc.sizingOptions = .intrinsicContentSize
        }
        if #available(iOS 16.4, *) {
            hc.safeAreaRegions = []
        }
        hc.view.backgroundColor = .clear
        return hc
    }

    private func rebuildPanes() {
        for host in [originalHost, translatedHost] {
            host?.view.removeFromSuperview()
            host?.removeFromParent()
        }

        let original = makePane(
            title: NSLocalizedString("ORIGINAL_TEXT"),
            text: originalText,
            placeholder: ""
        )
        let translated = makePane(
            title: TranslationSettings.targetLanguage.displayName,
            text: translatedText,
            placeholder: NSLocalizedString("TRANSLATION_NOT_READY")
        )
        originalHost = original
        translatedHost = translated

        for (host, scrollView) in [(original, originalScrollView), (translated, translatedScrollView)] {
            addChild(host)
            scrollView.addSubview(host.view)
            host.didMove(toParent: self)
            host.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                host.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
                host.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
                host.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
                host.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
            ])
        }
        view.layoutIfNeeded()
    }

    private func refreshPreservingPosition() {
        let fraction = scrollFraction(of: originalScrollView)
        rebuildPanes()
        setScrollFraction(fraction, on: originalScrollView)
        setScrollFraction(fraction, on: translatedScrollView)
    }

    /// Re-resolve the translated text from the cache and refresh the pane.
    private func reloadTranslation() {
        guard let chapterID, let originalText else { return }
        Task { @MainActor in
            await TranslationManager.shared.preload(id: chapterID)
            let content = TranslationManager.shared.displayContent(
                id: chapterID,
                originalText: originalText,
                mode: .translated
            )
            if case .translated(let text) = content {
                translatedText = text
            } else if TranslationManager.shared.cachedTranslation(id: chapterID) == nil {
                translatedText = nil
            }
            refreshPreservingPosition()
        }
    }

    // MARK: - Chapter Loading

    private func loadChapter(_ chapter: AidokuRunner.Chapter, restorePosition: Bool) async {
        self.chapter = chapter
        hasReachedEnd = false
        lastReportedPage = 0

        await viewModel.loadPages(chapter: chapter)

        // non-text chapters are handled by the image readers — inform the
        // parent so it can switch away
        guard !viewModel.pages.isEmpty, viewModel.pages.allSatisfy({ $0.isTextPage }) else {
            delegate?.setPages(viewModel.pages)
            return
        }

        originalText = ChapterTextLoader.text(fromOldPages: viewModel.pages)

        if let chapterID {
            await TranslationManager.shared.preload(id: chapterID)
            if TranslationManager.shared.cachedTranslation(id: chapterID) != nil, let originalText {
                let content = TranslationManager.shared.displayContent(
                    id: chapterID,
                    originalText: originalText,
                    mode: .translated
                )
                if case .translated(let text) = content {
                    translatedText = text
                }
            } else {
                translatedText = nil
            }
        }

        delegate?.setPages(viewModel.pages)
        rebuildPanes()
        updateEstimatedPageCount()

        if restorePosition, let saved = await loadReadingProgress(for: chapter.key) {
            isRestoringPosition = true
            setScrollFraction(saved, on: originalScrollView)
            setScrollFraction(saved, on: translatedScrollView)
            let page = min(estimatedPageCount, Int(saved * CGFloat(estimatedPageCount)) + 1)
            lastReportedPage = page
            delegate?.setCurrentPage(page, position: saved)
            isRestoringPosition = false
            // hosting heights settle over the next layout passes — re-apply
            DispatchQueue.main.async { [weak self] in
                guard let self, self.chapter == chapter else { return }
                self.view.layoutIfNeeded()
                self.setScrollFraction(saved, on: self.originalScrollView)
                self.setScrollFraction(saved, on: self.translatedScrollView)
            }
        } else {
            setScrollFraction(0, on: originalScrollView)
            setScrollFraction(0, on: translatedScrollView)
        }
    }

    private func loadReadingProgress(for chapterKey: String) async -> CGFloat? {
        await CoreDataManager.shared.container.performBackgroundTask { [weak self] context in
            guard let self else { return nil }
            let object = CoreDataManager.shared.getHistory(
                sourceId: self.viewModel.manga.sourceKey,
                mangaId: self.viewModel.manga.key,
                chapterId: chapterKey,
                context: context
            )
            return object?.scrollPosition.map { CGFloat($0.doubleValue) }
        }
    }

    // MARK: - Scrolling Helpers

    private func scrollableRange(of scrollView: UIScrollView) -> CGFloat {
        max(
            1,
            scrollView.contentSize.height
                + scrollView.contentInset.top + scrollView.contentInset.bottom
                - scrollView.bounds.height
        )
    }

    private func scrollFraction(of scrollView: UIScrollView) -> CGFloat {
        let offset = scrollView.contentOffset.y + scrollView.contentInset.top
        return min(1, max(0, offset / scrollableRange(of: scrollView)))
    }

    private func setScrollFraction(_ fraction: CGFloat, on scrollView: UIScrollView) {
        let target = fraction * scrollableRange(of: scrollView) - scrollView.contentInset.top
        scrollView.contentOffset = CGPoint(x: 0, y: target)
    }

    private func updateEstimatedPageCount() {
        let screenHeight = originalScrollView.bounds.height
        let contentHeight = originalScrollView.contentSize.height
        guard screenHeight > 0, contentHeight > 0 else { return }
        let newCount = max(1, Int(ceil(contentHeight / screenHeight)))
        if newCount != estimatedPageCount, let firstPage = viewModel.pages.first {
            estimatedPageCount = newCount
            delegate?.setPages(Array(repeating: firstPage, count: newCount))
        }
    }

    private func reportProgress(fraction: CGFloat) {
        let page = min(estimatedPageCount, Int(fraction * CGFloat(estimatedPageCount)) + 1)
        lastReportedPage = page
        if fraction >= 0.98 && !hasReachedEnd {
            hasReachedEnd = true
            delegate?.setCurrentPage(page, position: Double(fraction))
            delegate?.setCompleted()
        } else {
            delegate?.setCurrentPage(page, position: Double(fraction))
        }
    }
}

// MARK: - Reader Delegate
extension ReaderParallelTextViewController: ReaderReaderDelegate {
    func moveLeft() {
        step(by: -1)
    }

    func moveRight() {
        step(by: 1)
    }

    private func step(by direction: CGFloat) {
        let animated = UserDefaults.standard.bool(forKey: "Reader.animatePageTransitions")
        let fraction = scrollFraction(of: originalScrollView)

        // at the edges, move between chapters
        if direction > 0 && fraction >= 0.999 {
            if let next = delegate?.getNextChapter() {
                delegate?.setChapter(next)
                Task { await loadChapter(next, restorePosition: false) }
            }
            return
        }
        if direction < 0 && fraction <= 0.001 {
            if let previous = delegate?.getPreviousChapter() {
                delegate?.setChapter(previous)
                Task {
                    await loadChapter(previous, restorePosition: false)
                    setScrollFraction(1, on: originalScrollView)
                    setScrollFraction(1, on: translatedScrollView)
                }
            }
            return
        }

        let stepHeight = originalScrollView.bounds.height * 2 / 3
        let delta = direction * stepHeight / scrollableRange(of: originalScrollView)
        let target = min(1, max(0, fraction + delta))
        isSyncingScroll = true
        if animated {
            UIView.animate(withDuration: 0.2) {
                self.setScrollFraction(target, on: self.originalScrollView)
                self.setScrollFraction(target, on: self.translatedScrollView)
            } completion: { _ in
                self.isSyncingScroll = false
            }
        } else {
            setScrollFraction(target, on: originalScrollView)
            setScrollFraction(target, on: translatedScrollView)
            isSyncingScroll = false
        }
        reportProgress(fraction: target)
    }

    func sliderMoved(value: CGFloat) {
        isSyncingScroll = true
        setScrollFraction(value, on: originalScrollView)
        setScrollFraction(value, on: translatedScrollView)
        isSyncingScroll = false
        let page = max(1, min(Int(value * CGFloat(estimatedPageCount - 1)) + 1, estimatedPageCount))
        delegate?.displayPage(page)
    }

    func sliderStopped(value: CGFloat) {
        reportProgress(fraction: value)
    }

    func setChapter(_ chapter: AidokuRunner.Chapter, startPage: Int) {
        guard chapter != self.chapter else { return }
        Task {
            await loadChapter(chapter, restorePosition: startPage > 0)
        }
    }
}

// MARK: - Scroll View Delegate
extension ReaderParallelTextViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isSyncingScroll, !isRestoringPosition else { return }
        // only propagate user-driven scrolling to avoid feedback loops
        guard scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating else { return }

        let other = scrollView === originalScrollView ? translatedScrollView : originalScrollView
        let fraction = scrollFraction(of: scrollView)
        isSyncingScroll = true
        setScrollFraction(fraction, on: other)
        isSyncingScroll = false

        reportProgress(fraction: fraction)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if UserDefaults.standard.bool(forKey: "Reader.hideBarsOnSwipe") {
            delegate?.hideBars()
        }
    }
}

import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ChatPresentationInterfaceState
import ChatControllerInteraction
import ChatInputContextPanelNode
import ComponentFlow
import GlassBackgroundComponent
import TextFormat
import PatchgramDesignCore

private struct PatchgramCalcmulaResponse: Decodable {
    struct Value: Decodable {
        let formatted: String
    }

    struct Warning: Decodable {
        struct Suggestion: Decodable {
            let expression: String?
            let display: String?
        }

        let suggestion: Suggestion?
    }

    let ok: Bool
    let result: Value?
    let warnings: [Warning]?
}

private struct PatchgramCalcmulaRequest: Encodable {
    let q: String
}

/// One answer row. calcmula answers an ambiguous expression (`1000+8%`: 8/100 or 8% of 1000) with the literal result
/// plus a warning whose suggestion carries the other reading, which the site shows as a second answer.
private struct PatchgramCalcmulaAnswer: Equatable {
    let result: String
    let subtitle: String
}

/// calcmula writes its suggested expressions in English whatever the request (`lang`, `locale`, `Accept-Language` are all
/// ignored), so the connector words it uses are translated here. The Russian words are ones calcmula itself parses
/// (`1000+8% от этого`, `100 с 5%`, `100 без 5%`), so the subtitle stays a valid expression.
private func patchgramCalcmulaLocalizedExpression(_ expression: String, languageCode: String) -> String {
    guard languageCode.lowercased().hasPrefix("ru") else {
        return expression
    }
    let replacements: [(pattern: String, replacement: String)] = [
        ("\\bof it\\b", "от этого"),
        ("\\bwithout\\b", "без"),
        ("\\bwith\\b", "с")
    ]
    var result = expression
    for (pattern, replacement) in replacements {
        result = result.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
    }
    return result
}

private enum PatchgramCalcmulaPanelState {
    case loading
    case result([PatchgramCalcmulaAnswer])
    case failed
}

private final class PatchgramCalcmulaRowNode: HighlightableButtonNode {
    let iconBackgroundNode = ASDisplayNode()
    let resultIconTextNode = ImmediateTextNode()
    let resultTitleNode = ImmediateTextNode()
    let resultSubtitleNode = ImmediateTextNode()
    let separatorNode = ASDisplayNode()
    var answer: PatchgramCalcmulaAnswer?

    override init(pointerStyle: PointerStyle? = nil) {
        super.init(pointerStyle: pointerStyle)
        self.clipsToBounds = true
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
        self.iconBackgroundNode.isLayerBacked = true
        self.separatorNode.isLayerBacked = true
        self.resultIconTextNode.maximumNumberOfLines = 1
        self.resultTitleNode.maximumNumberOfLines = 1
        self.resultSubtitleNode.maximumNumberOfLines = 1
        self.addSubnode(self.iconBackgroundNode)
        self.addSubnode(self.resultIconTextNode)
        self.addSubnode(self.resultTitleNode)
        self.addSubnode(self.resultSubtitleNode)
        self.addSubnode(self.separatorNode)
    }
}

public final class PatchgramCalcmulaInputContextPanelNode: ChatInputContextPanelNode {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10.0
        configuration.timeoutIntervalForResource = 15.0
        configuration.httpAdditionalHeaders = ["Accept": "application/json"]
        return URLSession(configuration: configuration)
    }()

    private static let rowHeight: CGFloat = 75.0

    private weak var controllerInteraction: ChatControllerInteraction?

    /// Old Design draws the inline-results look of the stock app: an opaque, square-edged list background with plain
    /// separators, instead of the glass panel (read once, like the other context panels; a design change rebuilds the UI).
    private let isLegacyDesign: Bool
    private let backgroundView = GlassBackgroundView()
    private let legacyBackgroundView = UIView()
    private let legacyTopSeparatorView = UIView()
    private let rowsNode = ASDisplayNode()
    private var rowNodes: [PatchgramCalcmulaRowNode] = []

    private var input: PatchgramCalcmulaInput?
    private var giftIdsByEmojiId: [String: String] = [:]
    private var namesByGiftId: [String: String] = [:]
    private var panelState: PatchgramCalcmulaPanelState = .loading
    private var requestGeneration: Int = 0
    private var pendingRequest: DispatchWorkItem?
    private var dataTask: URLSessionDataTask?
    private var validLayout: (size: CGSize, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat)?
    private var currentTheme: PresentationTheme?
    private var isResultVisible = false

    private var activeBackgroundView: UIView {
        return self.isLegacyDesign ? self.legacyBackgroundView : self.backgroundView
    }

    public init(
        context: AccountContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        fontSize: PresentationFontSize,
        chatPresentationContext: ChatPresentationContext,
        controllerInteraction: ChatControllerInteraction,
        input: PatchgramCalcmulaInput
    ) {
        self.controllerInteraction = controllerInteraction
        self.isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled

        self.backgroundView.isUserInteractionEnabled = false
        self.legacyBackgroundView.isUserInteractionEnabled = false
        self.legacyTopSeparatorView.isUserInteractionEnabled = false

        super.init(context: context, theme: theme, strings: strings, fontSize: fontSize, chatPresentationContext: chatPresentationContext)

        self.isOpaque = false
        if self.isLegacyDesign {
            self.legacyBackgroundView.addSubview(self.legacyTopSeparatorView)
            self.view.addSubview(self.legacyBackgroundView)
        } else {
            self.view.addSubview(self.backgroundView)
        }
        self.addSubnode(self.rowsNode)
        self.updateInput(input)
    }

    deinit {
        self.pendingRequest?.cancel()
        self.dataTask?.cancel()
    }

    public func updateInput(_ input: PatchgramCalcmulaInput) {
        let previousInput = self.input
        self.input = input
        guard previousInput?.expression.string != input.expression.string || previousInput?.giftArguments != input.giftArguments else {
            return
        }

        self.requestGeneration += 1
        self.giftIdsByEmojiId = [:]
        self.namesByGiftId = [:]
        let generation = self.requestGeneration

        self.pendingRequest?.cancel()
        self.pendingRequest = nil
        self.dataTask?.cancel()
        self.dataTask = nil
        self.panelState = .loading
        self.updateContents(transition: .immediate)

        let workItem = DispatchWorkItem { [weak self] in
            self?.beginRequest(input: input, generation: generation)
        }
        self.pendingRequest = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    private func beginRequest(input: PatchgramCalcmulaInput, generation: Int) {
        guard generation == self.requestGeneration else {
            return
        }
        self.pendingRequest = nil

        if input.giftArguments.isEmpty {
            self.beginCalculation(input: input, queryExpression: input.expression.string, generation: generation)
        } else {
            PatchgramCalcmulaEmojiDictionary.shared.mapping(for: input.giftArguments.map { $0.fileId }) { [weak self] mapping in
                guard let self, generation == self.requestGeneration else { return }
                guard let query = patchgramCalcmulaGiftQuery(expression: input.expression.string, arguments: input.giftArguments, giftIdsByEmojiId: mapping) else {
                    self.panelState = .failed
                    self.updateContents(transition: .immediate)
                    return
                }
                self.giftIdsByEmojiId = mapping
                let giftIds = input.giftArguments.compactMap { mapping[String($0.fileId)].flatMap { Int64($0) } }
                PatchgramCalcmulaEmojiDictionary.names.mapping(for: giftIds) { [weak self] names in
                    guard let self, generation == self.requestGeneration else { return }
                    self.namesByGiftId = names
                    self.beginCalculation(input: input, queryExpression: query, generation: generation)
                }
            }
        }
    }

    private func beginCalculation(input: PatchgramCalcmulaInput, queryExpression: String, generation: Int) {
        guard let url = URL(string: "https://calcmula.app/api/calc"),
              let body = try? JSONEncoder().encode(PatchgramCalcmulaRequest(q: queryExpression)) else {
            self.panelState = .failed
            self.updateContents(transition: .immediate)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 10.0

        let task = Self.session.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self, generation == self.requestGeneration else {
                    return
                }
                self.dataTask = nil

                guard error == nil,
                      let response = response as? HTTPURLResponse,
                      (200 ..< 300).contains(response.statusCode),
                      let data,
                      let value = try? JSONDecoder().decode(PatchgramCalcmulaResponse.self, from: data),
                      value.ok,
                      let formatted = value.result?.formatted.trimmingCharacters(in: .whitespacesAndNewlines),
                      !formatted.isEmpty else {
                    self.panelState = .failed
                    self.updateContents(transition: .immediate)
                    return
                }

                var answers = [PatchgramCalcmulaAnswer(result: formatted, subtitle: "calcmula")]
                for warning in value.warnings ?? [] {
                    guard let suggestion = warning.suggestion,
                          let display = suggestion.display?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !display.isEmpty,
                          !answers.contains(where: { $0.result == display }) else {
                        continue
                    }
                    // A gift query's expression carries API-only gift ids, so it is not shown.
                    let expression = suggestion.expression?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let subtitle = (input.giftArguments.isEmpty && !expression.isEmpty) ? patchgramCalcmulaLocalizedExpression(expression, languageCode: self.strings.baseLanguageCode) : "calcmula"
                    answers.append(PatchgramCalcmulaAnswer(result: display, subtitle: subtitle))
                }
                self.panelState = .result(answers)
                self.updateContents(transition: .immediate)
            }
        }
        self.dataTask = task
        task.resume()
    }

    @objc private func rowPressed(_ sender: ASDisplayNode) {
        guard let row = sender as? PatchgramCalcmulaRowNode,
              let answer = row.answer,
              case .result = self.panelState,
              let input = self.input,
              let controllerInteraction = self.controllerInteraction,
              let interfaceInteraction = self.interfaceInteraction else {
            return
        }

        // Send the original attributed expression, never the API-only gift ID substitutions.
        let content = patchgramCalcmulaMessageContent(expression: input.expression, result: answer.result, giftArguments: input.giftArguments, giftIdsByEmojiId: self.giftIdsByEmojiId, namesByGiftId: self.namesByGiftId)
        interfaceInteraction.updateTextInputStateAndMode { _, inputMode in
            return (ChatTextInputState(content: content, selectionRange: content.length ..< content.length), inputMode)
        }
        DispatchQueue.main.async {
            controllerInteraction.sendCurrentMessage(false, nil)
        }
    }

    private func updateContents(transition: ContainedViewLayoutTransition) {
        guard let theme = self.currentTheme, let layout = self.validLayout else {
            return
        }

        guard case let .result(answers) = self.panelState, !answers.isEmpty else {
            self.rowsNode.isUserInteractionEnabled = false
            self.rowsNode.accessibilityElementsHidden = true
            self.activeBackgroundView.alpha = 0.0
            self.rowsNode.alpha = 0.0
            self.isResultVisible = false
            return
        }

        let primaryColor = theme.list.itemPrimaryTextColor
        let secondaryColor = theme.list.itemSecondaryTextColor
        let separatorColor = theme.list.itemPlainSeparatorColor

        while self.rowNodes.count < answers.count {
            let row = PatchgramCalcmulaRowNode()
            row.addTarget(self, action: #selector(self.rowPressed(_:)), forControlEvents: .touchUpInside)
            self.rowsNode.addSubnode(row)
            self.rowNodes.append(row)
        }
        while self.rowNodes.count > answers.count {
            self.rowNodes.removeLast().removeFromSupernode()
        }

        let wasResultVisible = self.isResultVisible
        self.isResultVisible = true
        self.rowsNode.isUserInteractionEnabled = true
        self.rowsNode.accessibilityElementsHidden = false

        let rowHeight = Self.rowHeight
        let rowsHeight = rowHeight * CGFloat(answers.count)
        let rowsFrame = CGRect(
            x: 0.0,
            y: max(0.0, layout.size.height - layout.bottomInset - rowsHeight),
            width: layout.size.width,
            height: rowsHeight
        )
        transition.updateFrame(node: self.rowsNode, frame: rowsFrame)

        let iconSide: CGFloat = 55.0
        let iconX: CGFloat = self.isLegacyDesign ? 12.0 : 10.0
        let textX: CGFloat = self.isLegacyDesign ? 80.0 : 79.0
        let textWidth = max(1.0, rowsFrame.width - textX - 14.0)
        let separatorHeight = UIScreenPixel

        for (index, answer) in answers.enumerated() {
            let row = self.rowNodes[index]
            row.answer = answer
            row.backgroundColor = .clear
            row.iconBackgroundNode.backgroundColor = UIColor(rgb: 0xdfdfdf)
            row.iconBackgroundNode.cornerRadius = 2.0
            row.resultIconTextNode.attributedText = NSAttributedString(string: "f(x)", font: Font.medium(19.0), textColor: .white)
            row.resultTitleNode.attributedText = NSAttributedString(string: answer.result, font: Font.medium(16.0), textColor: primaryColor)
            row.resultSubtitleNode.attributedText = NSAttributedString(string: answer.subtitle, font: Font.regular(15.0), textColor: secondaryColor)
            row.accessibilityLabel = "\(answer.subtitle), \(answer.result)"

            let rowFrame = CGRect(x: 0.0, y: rowHeight * CGFloat(index), width: rowsFrame.width, height: rowHeight)
            transition.updateFrame(node: row, frame: rowFrame)

            let iconFrame = CGRect(x: iconX, y: floor((rowHeight - iconSide) * 0.5), width: iconSide, height: iconSide)
            row.iconBackgroundNode.frame = iconFrame
            let iconTextSize = row.resultIconTextNode.updateLayout(iconFrame.size)
            row.resultIconTextNode.frame = CGRect(
                x: iconFrame.midX - iconTextSize.width * 0.5,
                y: iconFrame.midY - iconTextSize.height * 0.5,
                width: iconTextSize.width,
                height: iconTextSize.height
            )

            let titleSize = row.resultTitleNode.updateLayout(CGSize(width: textWidth, height: 24.0))
            let subtitleSize = row.resultSubtitleNode.updateLayout(CGSize(width: textWidth, height: 22.0))
            let textY = floor((rowHeight - titleSize.height - subtitleSize.height - 3.0) * 0.5)
            row.resultTitleNode.frame = CGRect(x: textX, y: textY, width: textWidth, height: titleSize.height)
            row.resultSubtitleNode.frame = CGRect(x: textX, y: textY + titleSize.height + 3.0, width: textWidth, height: subtitleSize.height)

            // A separator under every row but the last, from the text edge as in the stock results list.
            row.separatorNode.backgroundColor = separatorColor
            row.separatorNode.isHidden = index == answers.count - 1
            row.separatorNode.frame = CGRect(x: textX, y: rowHeight - separatorHeight, width: rowsFrame.width - textX, height: separatorHeight)
        }

        if self.isLegacyDesign {
            let backgroundFrame = CGRect(
                x: 0.0,
                y: rowsFrame.minY,
                width: layout.size.width,
                height: max(rowsHeight, layout.size.height - rowsFrame.minY)
            )
            self.legacyBackgroundView.backgroundColor = theme.list.plainBackgroundColor
            self.legacyTopSeparatorView.backgroundColor = separatorColor
            transition.updateFrame(view: self.legacyBackgroundView, frame: backgroundFrame)
            self.legacyTopSeparatorView.frame = CGRect(x: 0.0, y: 0.0, width: backgroundFrame.width, height: separatorHeight)
        } else {
            let backgroundFrame = CGRect(
                x: 0.0,
                y: rowsFrame.minY,
                width: layout.size.width,
                height: max(rowsHeight, layout.size.height - rowsFrame.minY + 32.0)
            )
            transition.updateFrame(view: self.backgroundView, frame: backgroundFrame)
            self.backgroundView.update(
                size: backgroundFrame.size,
                cornerRadius: 20.0,
                isDark: theme.overallDarkAppearance,
                tintColor: .init(kind: .panel),
                transition: ComponentTransition(transition)
            )
        }

        self.activeBackgroundView.alpha = 1.0
        self.rowsNode.alpha = 1.0
        if !wasResultVisible {
            for layer in [self.activeBackgroundView.layer, self.rowsNode.layer] {
                layer.animatePosition(
                    from: CGPoint(x: 0.0, y: 32.0),
                    to: .zero,
                    duration: 0.25,
                    timingFunction: kCAMediaTimingFunctionSpring,
                    additive: true
                )
                layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.18)
            }
        }
    }

    public override func updateLayout(
        size: CGSize,
        leftInset: CGFloat,
        rightInset: CGFloat,
        bottomInset: CGFloat,
        transition: ContainedViewLayoutTransition,
        interfaceState: ChatPresentationInterfaceState
    ) {
        self.validLayout = (size, leftInset, rightInset, bottomInset)
        self.currentTheme = interfaceState.theme
        self.updateContents(transition: transition)
    }

    public override func animateOut(completion: @escaping () -> Void) {
        guard self.isResultVisible else {
            completion()
            return
        }
        self.activeBackgroundView.layer.animatePosition(
            from: .zero,
            to: CGPoint(x: 0.0, y: 58.0),
            duration: 0.2,
            timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue,
            removeOnCompletion: false,
            additive: true
        )
        self.activeBackgroundView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.16, removeOnCompletion: false)
        self.rowsNode.layer.animatePosition(
            from: .zero,
            to: CGPoint(x: 0.0, y: 58.0),
            duration: 0.2,
            timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue,
            removeOnCompletion: false,
            additive: true,
            completion: { _ in completion() }
        )
        self.rowsNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.16, removeOnCompletion: false)
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard case .result = self.panelState, self.rowsNode.frame.contains(point) else {
            return nil
        }
        let rowsPoint = self.view.convert(point, to: self.rowsNode.view)
        for row in self.rowNodes where row.frame.contains(rowsPoint) {
            return row.view
        }
        return nil
    }
}

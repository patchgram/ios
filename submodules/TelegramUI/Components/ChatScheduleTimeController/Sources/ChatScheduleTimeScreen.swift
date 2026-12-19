import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import ViewControllerComponent
import TelegramPresentationData
import TelegramStringFormatting
import TextFormat
import AccountContext
import SheetComponent
import ButtonComponent
import PlainButtonComponent
import BundleIconComponent
import LottieAnimationComponent
import GlassBackgroundComponent
import GlassBarButtonComponent
import DatePickerNode
import UndoUI
import TooltipUI
import PatchgramDesignCore

private let calendar = Calendar(identifier: .gregorian)

private final class ChatScheduleTimeSheetContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    public class ExternalState {
        public fileprivate(set) var repeatValueFrame: CGRect
        
        public init() {
            self.repeatValueFrame = .zero
        }
    }
    
    let context: AccountContext
    let mode: ChatScheduleTimeScreen.Mode
    let currentTime: Int32?
    let currentRepeatPeriod: Int32?
    let suggestedTime: Int32?
    let minimalTime: Int32?
    let silentPosting: Bool
    /// The size of the screen the sheet rises in, to keep the header clear of a top corner block it can reach.
    let screenSize: CGSize
    let externalState: ExternalState
    let dismiss: () -> Void
    
    init(
        context: AccountContext,
        mode: ChatScheduleTimeScreen.Mode,
        currentTime: Int32?,
        currentRepeatPeriod: Int32?,
        suggestedTime: Int32?,
        minimalTime: Int32?,
        silentPosting: Bool,
        screenSize: CGSize,
        externalState: ExternalState,
        dismiss: @escaping () -> Void
    ) {
        self.context = context
        self.mode = mode
        self.currentTime = currentTime
        self.currentRepeatPeriod = currentRepeatPeriod
        self.suggestedTime = suggestedTime
        self.minimalTime = minimalTime
        self.silentPosting = silentPosting
        self.screenSize = screenSize
        self.externalState = externalState
        self.dismiss = dismiss
    }
    
    static func ==(lhs: ChatScheduleTimeSheetContentComponent, rhs: ChatScheduleTimeSheetContentComponent) -> Bool {
        if lhs.screenSize != rhs.screenSize {
            return false
        }
        return true
    }
    
    final class View: UIView, UITextFieldDelegate {
        private let cancel = ComponentView<Empty>()
        private let silent = ComponentView<Empty>()
        
        private let title = ComponentView<Empty>()
        private let button = ComponentView<Empty>()
        private let secondaryButton = ComponentView<Empty>()
        
        private var datePicker: DatePickerNode?
        
        private let topSeparator = SimpleLayer()
        
        private let timeTitle = ComponentView<Empty>()
        private let timeValue = ComponentView<Empty>()
        /// Patchgram: the keyboard button beside the time, which turns the time's bubble into a field to type it in.
        private let timeKeyboardButton = ComponentView<Empty>()
        private var timeTextField: UITextField?
        private let timeTextFieldBackground = SimpleLayer()
        private var isTypingTime = false
        /// The day a typed time lands on (before the next-day rule): the day shown when typing began, or the one picked
        /// in the calendar since. Without it, a time typed past today's moved the day, and every later digit was laid on
        /// the next day.
        private var typingBaseDay: Date?
        
        private let bottomSeparator = SimpleLayer()
        
        private let repeatTitle = ComponentView<Empty>()
        private let repeatValue = ComponentView<Empty>()
        
        private var timePicker = ComponentView<Empty>()
        private var repeatPicker = ComponentView<Empty>()
        
        private var component: ChatScheduleTimeSheetContentComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        
        private var isUpdating = false
        
        private var monthHeight: CGFloat?
        
        private var isSilentPosting = false
        
        private var date: Date?
        private var minDate: Date?
        private var maxDate: Date?
        
        private var isPickingTime = false
        private var isPickingRepeatPeriod = false
                
        private var repeatPeriod: Int32?
        
        private let dateFormatter: DateFormatter
        
        /// Old Design draws the 12.0 sheet chrome: a text Cancel button, a plain mute icon and flat buttons.
        private let usesOldDesign = PatchgramDesign.isLegacyDesignEnabled
        
        override init(frame: CGRect) {
            self.dateFormatter = DateFormatter()
            self.dateFormatter.timeStyle = .none
            self.dateFormatter.dateStyle = .short
            self.dateFormatter.timeZone = TimeZone.current
            
            super.init(frame: frame)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        private func updateMinimumDate(currentTime: Int32? = nil, minimalTime: Int32? = nil) {
            let timeZone = TimeZone(secondsFromGMT: 0)!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let currentDate = Date()
            var components = calendar.dateComponents(Set([.era, .year, .month, .day, .hour, .minute, .second]), from: currentDate)
            components.second = 0
            let minute = (components.minute ?? 0) % 5
            
            let next1MinDate = calendar.date(byAdding: .minute, value: 1, to: calendar.date(from: components)!)
            let next5MinDate = calendar.date(byAdding: .minute, value: 5 - minute, to: calendar.date(from: components)!)
            
            if let date = calendar.date(byAdding: .day, value: 365, to: currentDate) {
                self.maxDate = date
            }
            
            if let next1MinDate = next1MinDate, let next5MinDate = next5MinDate {
                let minimalTimeValue = minimalTime.flatMap(Double.init) ?? 0.0
                self.minDate = max(next1MinDate, Date(timeIntervalSince1970: minimalTimeValue))
                if let currentTime = currentTime, Double(currentTime) > max(currentDate.timeIntervalSince1970, minimalTimeValue) {
                    self.date = Date(timeIntervalSince1970: Double(currentTime))
                } else {
                    self.date = next5MinDate
                }
            }
        }
        
        private func beginTypingTime() {
            self.isPickingTime = false
            self.isPickingRepeatPeriod = false
            self.isTypingTime = true
            self.typingBaseDay = self.date ?? Date()
            // The field is made by the update and focused there.
            self.state?.updated(transition: .easeInOut(duration: 0.2))
        }
        
        /// `apply`: take what was typed if it reads as a time (it was already taken while typing if it did).
        private func endTypingTime(apply: Bool) {
            guard self.isTypingTime else {
                return
            }
            if apply, let text = self.timeTextField?.text {
                let _ = self.applyTypedTime(text)
            }
            self.isTypingTime = false
            self.timeTextField?.resignFirstResponder()
            self.state?.updated(transition: .easeInOut(duration: 0.2))
        }
        
        private func applyTypedTime(_ text: String) -> Bool {
            let current = self.typingBaseDay ?? self.date ?? Date()
            var localCalendar = Calendar(identifier: .gregorian)
            localCalendar.timeZone = TimeZone.current
            // The field takes 24-hour digits only (`patchgramMaskedTypedTime`), on any clock.
            guard let time = patchgramParseTypedTime(text, uses12HourClock: false, currentHour: 0) else {
                return false
            }
            var components = localCalendar.dateComponents([.era, .year, .month, .day], from: current)
            components.hour = time.hour
            components.minute = time.minute
            components.second = time.second
            guard var date = localCalendar.date(from: components) else {
                return false
            }
            // As the picker does: a time already past today means the next day.
            if let minDate = self.minDate, date < minDate, let nextDay = localCalendar.date(byAdding: .day, value: 1, to: date) {
                date = nextDay
            }
            if let maxDate = self.maxDate, date > maxDate {
                return false
            }
            self.date = date
            self.datePicker?.date = date
            return true
        }
        
        @objc private func timeTextFieldChanged() {
            // Taken as typed once the hour is whole.
            if let text = self.timeTextField?.text, text.filter({ $0.isNumber }).count >= 2, self.applyTypedTime(text) {
                self.state?.updated()
            }
        }
        
        private func shakeTimeTextField(_ textField: UITextField) {
            let shake = CAKeyframeAnimation(keyPath: "position.x")
            shake.values = [0.0, -8.0, 8.0, -6.0, 6.0, -3.0, 3.0, 0.0] as [NSNumber]
            shake.duration = 0.4
            shake.isAdditive = true
            textField.layer.add(shake, forKey: "shake")
            self.timeTextFieldBackground.add(shake, forKey: "shake")
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        
        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            guard textField === self.timeTextField else {
                return true
            }
            let current = textField.text ?? ""
            let updated = (current as NSString).replacingCharacters(in: range, with: string)
            guard let masked = patchgramMaskedTypedTime(previous: current, updated: updated, isDeletion: string.isEmpty) else {
                // A digit that cannot start a valid time here (25:…, 12:7…), or not a digit at all.
                self.shakeTimeTextField(textField)
                return false
            }
            textField.text = masked
            self.timeTextFieldChanged()
            return false
        }
        
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if self.applyTypedTime(textField.text ?? "") {
                self.endTypingTime(apply: false)
            } else {
                self.shakeTimeTextField(textField)
            }
            return false
        }
        
        func textFieldDidEndEditing(_ textField: UITextField) {
            if textField === self.timeTextField {
                self.endTypingTime(apply: true)
            }
        }
        
        private func presentSilentPostingTooltip() {
            guard let component = self.component, let sourceView = self.silent.view else {
                return
            }

            let peerId: EnginePeer.Id?
            switch component.mode {
            case let .scheduledMessages(peerIdValue, _):
                peerId = peerIdValue
            case .reminders:
                peerId = component.context.account.peerId
            default:
                peerId = nil
            }
            guard let peerId else {
                return
            }
            
            let isSilentPosting = self.isSilentPosting
            let _ = (component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, let peer, let environment = self.environment, let controller = self.environment?.controller() else {
                    return
                }
                var isChannel = false
                if case let .channel(channel) = peer, case .broadcast = channel.info {
                    isChannel = true
                }
                let text: String
                if case let .user(user) = peer {
                    if user.id == component.context.account.peerId {
                        if isSilentPosting {
                            text = environment.strings.ScheduleMessage_SilentPosting_YouEnabled
                        } else {
                            text = environment.strings.ScheduleMessage_SilentPosting_YouDisabled
                        }
                    } else {
                        if isSilentPosting {
                            text = environment.strings.ScheduleMessage_SilentPosting_UserEnabled(peer.compactDisplayTitle).string
                        } else {
                            text = environment.strings.ScheduleMessage_SilentPosting_UserDisabled(peer.compactDisplayTitle).string
                        }
                    }
                } else if isChannel {
                    if isSilentPosting {
                        text = environment.strings.ScheduleMessage_SilentPosting_ChannelEnabled
                    } else {
                        text = environment.strings.ScheduleMessage_SilentPosting_ChannelDisabled
                    }
                } else {
                    if isSilentPosting {
                        text = environment.strings.ScheduleMessage_SilentPosting_GroupEnabled
                    } else {
                        text = environment.strings.ScheduleMessage_SilentPosting_GroupDisabled
                    }
                }

                let sourceFrame = sourceView.convert(sourceView.bounds, to: nil)
                controller.present(TooltipScreen(account: component.context.account, sharedContext: component.context.sharedContext, text: .plain(text: text), style: .default, icon: .none, location: .point(sourceFrame, .bottom), shouldDismissOnTouch: { _, _ in
                    return .dismiss(consume: false)
                }), in: .window(.root))
            })
        }
        
        func update(component: ChatScheduleTimeSheetContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            let environment = environment[EnvironmentType.self].value
            
            let themeUpdated = self.environment?.theme != environment.theme
            
            self.environment = environment
            
            if self.component == nil {
                self.isSilentPosting = component.silentPosting
                switch component.mode {
                case .format, .search:
                    self.minDate = Date(timeIntervalSince1970: 0.0)
                    self.maxDate = Date(timeIntervalSince1970: Double(Int32.max - 1))
                    if let currentTime = component.currentTime {
                        self.date = Date(timeIntervalSince1970: Double(currentTime))
                    } else if let suggestedTime = component.suggestedTime {
                        self.date = Date(timeIntervalSince1970: Double(suggestedTime))
                    } else {
                        self.date = Date()
                    }
                default:
                    self.updateMinimumDate(currentTime: component.currentTime, minimalTime: component.minimalTime)
                }
                self.repeatPeriod = component.currentRepeatPeriod
            }
                        
            self.component = component
            self.state = state
            
            let strings = environment.strings
            
            let sideInset: CGFloat = 39.0
            
            var contentHeight: CGFloat = 0.0
            // Old Design's header is the 12.0 one: Cancel and the title on one 20pt line at y 16, not 44pt glass buttons.
            let headerOffset: CGFloat = self.usesOldDesign ? -11.0 : 0.0
            contentHeight += 30.0 + headerOffset
                        
            let title: String
            switch component.mode {
            case .scheduledMessages:
                title = strings.Conversation_ScheduleMessage_Title
            case .reminders:
                title = strings.Conversation_SetReminder_Title
            case .format:
                title = strings.Conversation_FormatDate_Title
            case .poll:
                title = strings.CreatePoll_Deadline_Title
            case .search:
                title = strings.Conversation_CalendarSearch_Title
            }
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    Text(text: title, font: self.usesOldDesign ? Font.bold(17.0) : Font.semibold(17.0), color: environment.theme.actionSheet.primaryTextColor)
                ),
                environment: {},
                containerSize: availableSize
            )
            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - titleSize.width) / 2.0), y: 27.0 + headerOffset), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: titleFrame)
            }
            contentHeight += 62.0
            
            var added = false
            let datePicker: DatePickerNode
            if let current = self.datePicker {
                datePicker = current
                
                if themeUpdated {
                    datePicker.updateTheme(DatePickerTheme(theme: environment.theme))
                }
            } else {
                added = true
                datePicker = DatePickerNode(
                    theme: DatePickerTheme(theme: environment.theme),
                    strings: strings,
                    dateTimeFormat: environment.dateTimeFormat,
                    hasValueRow: false
                )
                datePicker.valueUpdated = { [weak self] date in
                    if let self {
                        if self.isTypingTime {
                            self.typingBaseDay = date
                        }
                        self.date = date
                        self.state?.updated()
                    }
                }
                self.addSubview(datePicker.view)
                self.datePicker = datePicker
            }
            datePicker.heightUpdated = { [weak self] height in
                guard let self else {
                    return
                }
                var transition = ComponentTransition.spring(duration: 0.3)
                if self.monthHeight == nil {
                    transition = .immediate
                }
                if height != self.monthHeight {
                    self.monthHeight = height
                    if !self.isUpdating {
                        self.state?.updated(transition: transition)
                    }
                }
            }
            datePicker.displayDateSelection = true
            
            if let minDate = self.minDate {
                datePicker.minimumDate = minDate
            } else {
                datePicker.minimumDate = Date()
            }
            if let maxDate = self.maxDate {
                datePicker.maximumDate = maxDate
            }
            
            if added {
                datePicker.date = self.date
            }
            
            let constrainedWidth = min(390.0, availableSize.width)
            let cellSize = floor((constrainedWidth - 12.0 * 2.0) / 7.0)
            let pickerHeight = 59.0 + cellSize * 6.0
            
            let datePickerSize = CGSize(width: availableSize.width - 22.0, height: pickerHeight)
            datePicker.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - datePickerSize.width) / 2.0), y: contentHeight), size: datePickerSize)
            datePicker.updateLayout(size: datePickerSize, transition: .immediate)
            
            if let monthHeight = self.monthHeight {
                contentHeight += monthHeight + 79.0
            } else {
                contentHeight += pickerHeight
            }
            
            let date = self.date ?? Date()
            var timeValueFrame: CGRect?
            
            switch component.mode {
            case .search:
                break
            default:
                transition.setFrame(layer: self.topSeparator, frame: CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: availableSize.width - sideInset * 2.0, height: UIScreenPixel)))
                self.topSeparator.backgroundColor = environment.theme.list.itemBlocksSeparatorColor.cgColor
                if self.topSeparator.superlayer == nil {
                    self.layer.addSublayer(self.topSeparator)
                }
                
                let timeTitleSize = self.timeTitle.update(
                    transition: transition,
                    component: AnyComponent(
                        Text(text: strings.ScheduleMessage_Time, font: Font.regular(17.0), color: environment.theme.actionSheet.primaryTextColor)
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                let timeTitleFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight + 16.0), size: timeTitleSize)
                if let timeTitleView = self.timeTitle.view {
                    if timeTitleView.superview == nil {
                        self.addSubview(timeTitleView)
                    }
                    transition.setFrame(view: timeTitleView, frame: timeTitleFrame)
                }
                
                var t: time_t = Int(date.timeIntervalSince1970)
                var timeinfo = tm()
                localtime_r(&t, &timeinfo);
                
                let timeString = stringForShortTimestamp(hours: Int32(timeinfo.tm_hour), minutes: Int32(timeinfo.tm_min), seconds: Int32(timeinfo.tm_sec), dateTimeFormat: environment.dateTimeFormat)
                let timeValueSize = self.timeValue.update(
                    transition: transition,
                    component: AnyComponent(
                        PlainButtonComponent(
                            content: AnyComponent(
                                ButtonContentComponent(
                                    theme: environment.theme,
                                    text: timeString,
                                    isActive: self.isPickingTime,
                                    isLocked: false
                                )
                            ),
                            action: { [weak self] in
                                guard let self else {
                                    return
                                }
                                if self.isTypingTime {
                                    self.endTypingTime(apply: true)
                                    return
                                }
                                if self.isPickingRepeatPeriod {
                                    self.isPickingRepeatPeriod = false
                                } else {
                                    self.isPickingTime = !self.isPickingTime
                                }
                                self.state?.updated()
                            },
                            animateScale: false,
                            accessibility: ComponentAccessibility(label: strings.ScheduleMessage_Time, value: timeString, traits: self.isPickingTime ? .selected : [])
                        )
                    ),
                    environment: {
                    },
                    containerSize: availableSize
                )
                let timeValueFrameValue = CGRect(origin: CGPoint(x: availableSize.width - sideInset - timeValueSize.width, y: contentHeight + 10.0), size: timeValueSize)
                timeValueFrame = timeValueFrameValue
                if let timeValueView = self.timeValue.view {
                    if timeValueView.superview == nil {
                        self.addSubview(timeValueView)
                    }
                    transition.setFrame(view: timeValueView, frame: timeValueFrameValue)
                    transition.setAlpha(view: timeValueView, alpha: self.isTypingTime ? 0.0 : 1.0)
                    timeValueView.isUserInteractionEnabled = !self.isTypingTime
                }
                
                // Typing the time: the bubble becomes a field of its own width or wider, in the accent colour as the
                // bubble is while its picker is open.
                let timeFieldWidth = max(timeValueSize.width, 124.0)
                let timeFieldFrame = CGRect(origin: CGPoint(x: availableSize.width - sideInset - timeFieldWidth, y: timeValueFrameValue.minY), size: CGSize(width: timeFieldWidth, height: timeValueSize.height))
                if self.isTypingTime {
                    let accentColor = environment.theme.actionSheet.controlAccentColor
                    let textField: UITextField
                    var textFieldTransition = transition
                    if let current = self.timeTextField {
                        textField = current
                    } else {
                        textFieldTransition = .immediate
                        textField = UITextField()
                        textField.font = Font.regular(17.0)
                        textField.textAlignment = .center
                        textField.keyboardType = .numbersAndPunctuation
                        textField.returnKeyType = .done
                        textField.autocorrectionType = .no
                        textField.autocapitalizationType = .none
                        textField.spellCheckingType = .no
                        textField.smartDashesType = .no
                        textField.text = patchgramTypedTimeText(hour: Int(timeinfo.tm_hour), minute: Int(timeinfo.tm_min), second: Int(timeinfo.tm_sec))
                        textField.placeholder = "00:00"
                        textField.delegate = self
                        textField.accessibilityLabel = strings.ScheduleMessage_Time
                        textField.addTarget(self, action: #selector(self.timeTextFieldChanged), for: .editingChanged)
                        self.timeTextField = textField
                        self.timeTextFieldBackground.frame = timeValueFrameValue
                        self.timeTextFieldBackground.cornerRadius = timeValueFrameValue.height / 2.0
                        self.timeTextFieldBackground.masksToBounds = true
                        self.layer.addSublayer(self.timeTextFieldBackground)
                        textField.frame = timeValueFrameValue
                        self.addSubview(textField)
                        self.timeTextFieldBackground.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                        textField.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                        // Typing replaces the time shown.
                        DispatchQueue.main.async { [weak self, weak textField] in
                            guard let self, let textField, self.timeTextField === textField else {
                                return
                            }
                            textField.becomeFirstResponder()
                            textField.selectedTextRange = textField.textRange(from: textField.beginningOfDocument, to: textField.endOfDocument)
                        }
                    }
                    textField.textColor = accentColor
                    textField.tintColor = accentColor
                    textField.keyboardAppearance = environment.theme.overallDarkAppearance ? .dark : .light
                    self.timeTextFieldBackground.backgroundColor = accentColor.withMultipliedAlpha(0.1).cgColor
                    let animatedTransition: ComponentTransition = textFieldTransition.animation.isImmediate ? .easeInOut(duration: 0.2) : textFieldTransition
                    animatedTransition.setFrame(layer: self.timeTextFieldBackground, frame: timeFieldFrame)
                    animatedTransition.setFrame(view: textField, frame: timeFieldFrame.insetBy(dx: 10.0, dy: 0.0))
                } else if let textField = self.timeTextField {
                    self.timeTextField = nil
                    let background = self.timeTextFieldBackground
                    textField.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        textField.removeFromSuperview()
                    })
                    background.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak self] _ in
                        guard let self, self.timeTextField == nil else {
                            return
                        }
                        background.removeAllAnimations()
                        background.removeFromSuperlayer()
                    })
                }
                
                let keyboardButtonSize = CGSize(width: timeValueSize.height, height: timeValueSize.height)
                let _ = self.timeKeyboardButton.update(
                    transition: transition,
                    component: AnyComponent(
                        PlainButtonComponent(
                            content: AnyComponent(
                                BundleIconComponent(
                                    name: "Chat/Input/Text/AccessoryIconKeyboard",
                                    tintColor: environment.theme.actionSheet.controlAccentColor,
                                    maxSize: CGSize(width: 22.0, height: 22.0)
                                )
                            ),
                            background: AnyComponent(
                                FilledRoundedRectangleComponent(
                                    color: self.isTypingTime ? environment.theme.actionSheet.controlAccentColor.withMultipliedAlpha(0.1) : environment.theme.actionSheet.primaryTextColor.withMultipliedAlpha(0.07),
                                    cornerRadius: .minEdge,
                                    smoothCorners: false
                                )
                            ),
                            minSize: keyboardButtonSize,
                            action: { [weak self] in
                                guard let self else {
                                    return
                                }
                                if self.isTypingTime {
                                    self.endTypingTime(apply: true)
                                } else {
                                    self.beginTypingTime()
                                }
                            },
                            animateScale: false,
                            accessibility: ComponentAccessibility(label: patchgramLocalized("Enter time"), traits: self.isTypingTime ? .selected : [])
                        )
                    ),
                    environment: {},
                    containerSize: keyboardButtonSize
                )
                let keyboardButtonMaxX = self.isTypingTime ? timeFieldFrame.minX : timeValueFrameValue.minX
                let keyboardButtonFrame = CGRect(origin: CGPoint(x: keyboardButtonMaxX - 8.0 - keyboardButtonSize.width, y: timeValueFrameValue.minY), size: keyboardButtonSize)
                if let keyboardButtonView = self.timeKeyboardButton.view {
                    if keyboardButtonView.superview == nil {
                        self.addSubview(keyboardButtonView)
                        keyboardButtonView.frame = keyboardButtonFrame
                    }
                    transition.setFrame(view: keyboardButtonView, frame: keyboardButtonFrame)
                }
                
                contentHeight += 56.0
            }
            
            var repeatValueFrame = CGRect()
            if case .format = component.mode {
                contentHeight += 8.0
            } else if case .search = component.mode {
                contentHeight += 8.0
            } else if case .poll = component.mode {
                contentHeight += 8.0
            } else {
                transition.setFrame(layer: self.bottomSeparator, frame: CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: CGSize(width: availableSize.width - sideInset * 2.0, height: UIScreenPixel)))
                self.bottomSeparator.backgroundColor = environment.theme.list.itemBlocksSeparatorColor.cgColor
                if self.bottomSeparator.superlayer == nil {
                    self.layer.addSublayer(self.bottomSeparator)
                }
                
                let repeatTitleSize = self.repeatTitle.update(
                    transition: transition,
                    component: AnyComponent(
                        Text(text: strings.ScheduleMessage_Repeat, font: Font.regular(17.0), color: environment.theme.actionSheet.primaryTextColor)
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                let repeatTitleFrame = CGRect(origin: CGPoint(x: sideInset, y: contentHeight + 16.0), size: repeatTitleSize)
                if let timeTitleView = self.repeatTitle.view {
                    if timeTitleView.superview == nil {
                        self.addSubview(timeTitleView)
                    }
                    transition.setFrame(view: timeTitleView, frame: repeatTitleFrame)
                }
                
                let repeatString: String
                if let repeatPeriod = self.repeatPeriod {
                    switch repeatPeriod {
                    case 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_Daily
                    case 7 * 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_Weekly
                    case 14 * 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_Biweekly
                    case 30 * 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_Monthly
                    case 91 * 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_3Months
                    case 182 * 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_6Months
                    case 365 * 86400:
                        repeatString = strings.ScheduleMessage_RepeatPeriod_Yearly
                    default:
                        repeatString = "\(repeatPeriod)s"
                    }
                } else {
                    repeatString = strings.ScheduleMessage_RepeatPeriod_Never
                }
                
                let repeatValueSize = self.repeatValue.update(
                    transition: transition,
                    component: AnyComponent(
                        PlainButtonComponent(
                            content: AnyComponent(
                                ButtonContentComponent(
                                    theme: environment.theme,
                                    text: repeatString,
                                    isActive: self.isPickingRepeatPeriod,
                                    isLocked: !component.context.isPremium
                                )
                            ),
                            action: { [weak self] in
                                guard let self else {
                                    return
                                }
                                if self.isTypingTime {
                                    self.endTypingTime(apply: true)
                                    return
                                }
                                if self.isPickingTime {
                                    self.isPickingTime = false
                                } else {
                                    self.isPickingRepeatPeriod = !self.isPickingRepeatPeriod
                                }
                                self.state?.updated()
                            },
                            accessibility: ComponentAccessibility(label: strings.ScheduleMessage_Repeat, value: repeatString, traits: self.isPickingRepeatPeriod ? .selected : [])
                        )
                    ),
                    environment: {
                    },
                    containerSize: availableSize
                )
                repeatValueFrame = CGRect(origin: CGPoint(x: availableSize.width - sideInset - repeatValueSize.width, y: contentHeight + 10.0), size: repeatValueSize)
                if let repeatValueView = self.repeatValue.view {
                    if repeatValueView.superview == nil {
                        self.addSubview(repeatValueView)
                    }
                    transition.setFrame(view: repeatValueView, frame: repeatValueFrame)
                }
                contentHeight += 70.0
            }
            
            // A time picked to the second says so on the button; a whole minute reads as before.
            let time = stringForMessageTimestamp(timestamp: Int32(date.timeIntervalSince1970), dateTimeFormat: environment.dateTimeFormat, withSeconds: Int(date.timeIntervalSince1970) % 60 != 0)
            let buttonTitle: String
            switch component.mode {
            case .scheduledMessages:
                if calendar.isDateInToday(date) {
                    buttonTitle = strings.Conversation_ScheduleMessage_SendToday(time).string
                } else if calendar.isDateInTomorrow(date) {
                    buttonTitle = strings.Conversation_ScheduleMessage_SendTomorrow(time).string
                } else {
                    buttonTitle = strings.Conversation_ScheduleMessage_SendOn(self.dateFormatter.string(from: date), time).string
                }
            case .reminders:
                if calendar.isDateInToday(date) {
                    buttonTitle = strings.Conversation_SetReminder_RemindToday(time).string
                } else if calendar.isDateInTomorrow(date) {
                    buttonTitle = strings.Conversation_SetReminder_RemindTomorrow(time).string
                } else {
                    buttonTitle = strings.Conversation_SetReminder_RemindOn(self.dateFormatter.string(from: date), time).string
                }
            case .format:
                buttonTitle = component.currentTime != nil ? strings.Conversation_FormatDate_EditDate : strings.Conversation_FormatDate_AddDate
            case .poll:
                buttonTitle = strings.CreatePoll_Deadline_SetDeadline
            case .search:
                buttonTitle = strings.Conversation_CalendarSearch_Done
            }
                
            let buttonInsets: UIEdgeInsets
            if self.usesOldDesign {
                buttonInsets = UIEdgeInsets(top: 0.0, left: 16.0, bottom: environment.safeInsets.bottom + 16.0, right: 16.0)
            } else {
                buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            }
            let buttonSize = self.button.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: environment.theme.list.itemCheckColors.fillColor,
                        foreground: environment.theme.list.itemCheckColors.foregroundColor,
                        pressedColor: environment.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8),
                    ),
                    content: AnyComponentWithIdentity(id: AnyHashable(0 as Int), component: AnyComponent(
                        Text(text: buttonTitle, font: Font.semibold(17.0), color: environment.theme.list.itemCheckColors.foregroundColor)
                    )),
                    isEnabled: true,
                    displaysProgress: false,
                    action: { [weak self] in
                        guard let self, let component = self.component, let controller = self.environment?.controller() as? ChatScheduleTimeScreen else {
                            return
                        }
                        controller.completion(
                            ChatScheduleTimeScreen.Result(
                                time: Int32(self.date?.timeIntervalSince1970 ?? 0),
                                repeatPeriod: self.repeatPeriod,
                                silentPosting: self.isSilentPosting
                            )
                        )
                        component.dismiss()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0)
            )
            let buttonFrame = CGRect(origin: CGPoint(x: buttonInsets.left, y: contentHeight), size: buttonSize)
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                transition.setFrame(view: buttonView, frame: buttonFrame)
            }
            contentHeight += buttonSize.height
            
            var isFormatOrSearch = false
            if case .format = component.mode {
                isFormatOrSearch = true
            } else if case .search = component.mode {
                isFormatOrSearch = true
            }
            if isFormatOrSearch && component.currentTime != nil {
                contentHeight += 8.0
                
                let buttonSize = self.secondaryButton.update(
                    transition: transition,
                    component: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: environment.theme.list.itemAccentColor.withMultipliedAlpha(0.1),
                            foreground: environment.theme.list.itemAccentColor,
                            pressedColor: environment.theme.list.itemAccentColor.withMultipliedAlpha(0.8),
                        ),
                        content: AnyComponentWithIdentity(id: AnyHashable(0 as Int), component: AnyComponent(
                            Text(text: strings.Conversation_FormatDate_RemoveDate, font: Font.semibold(17.0), color: environment.theme.list.itemAccentColor)
                        )),
                        isEnabled: true,
                        displaysProgress: false,
                        action: { [weak self] in
                            guard let self, let component = self.component, let controller = self.environment?.controller() as? ChatScheduleTimeScreen else {
                                return
                            }
                            controller.completion(
                                ChatScheduleTimeScreen.Result(
                                    time: 0,
                                    repeatPeriod: nil,
                                    silentPosting: false
                                )
                            )
                            component.dismiss()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0)
                )
                let buttonFrame = CGRect(origin: CGPoint(x: buttonInsets.left, y: contentHeight), size: buttonSize)
                if let buttonView = self.secondaryButton.view {
                    if buttonView.superview == nil {
                        self.addSubview(buttonView)
                    }
                    transition.setFrame(view: buttonView, frame: buttonFrame)
                }
                contentHeight += buttonSize.height
            } else if case .scheduledMessages(_, true) = component.mode {
                contentHeight += 8.0
                
                let buttonSize = self.secondaryButton.update(
                    transition: transition,
                    component: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: environment.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.1),
                            foreground: environment.theme.list.itemCheckColors.fillColor,
                            pressedColor: environment.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8),
                        ),
                        content: AnyComponentWithIdentity(id: AnyHashable(0 as Int), component: AnyComponent(
                            Text(text: strings.Conversation_ScheduleMessage_SendWhenOnline, font: Font.semibold(17.0), color: environment.theme.list.itemCheckColors.fillColor)
                        )),
                        isEnabled: true,
                        displaysProgress: false,
                        action: { [weak self] in
                            guard let self, let component = self.component, let controller = self.environment?.controller() as? ChatScheduleTimeScreen else {
                                return
                            }
                            controller.completion(
                                ChatScheduleTimeScreen.Result(
                                    time: scheduleWhenOnlineTimestamp,
                                    repeatPeriod: nil,
                                    silentPosting: self.isSilentPosting
                                )
                            )
                            component.dismiss()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0)
                )
                let buttonFrame = CGRect(origin: CGPoint(x: buttonInsets.left, y: contentHeight), size: buttonSize)
                if let buttonView = self.secondaryButton.view {
                    if buttonView.superview == nil {
                        self.addSubview(buttonView)
                    }
                    transition.setFrame(view: buttonView, frame: buttonFrame)
                }
                contentHeight += buttonSize.height
            }
            contentHeight += buttonInsets.bottom
            // While the time is typed the sheet rises above the keyboard (it keeps its bottom in view while there is one).
            if self.isTypingTime, environment.inputHeight > 0.0 {
                contentHeight += max(0.0, environment.inputHeight - environment.safeInsets.bottom)
            }
            
            let contentSize = CGSize(width: availableSize.width, height: contentHeight)
            
            // The calendar's header row (month arrows) keeps clear of a top corner block the sheet rises beside (iPhone
            // Duo, folded portrait: 84x170 at the top right), as the mute button does; see `sheetHeaderCornerInsets`.
            if let datePicker = self.datePicker {
                var headerTrailingInset: CGFloat = 0.0
                if environment.safeInsets.left > 0.0 || environment.safeInsets.right > 0.0 || environment.navigationBarTrailingButtonsInset > 0.0 {
                    let sheetMinY = component.screenSize.height - contentHeight - 6.0
                    headerTrailingInset = sheetHeaderCornerInsets(containerWidth: component.screenSize.width, sheetMinX: floorToScreenPixels((component.screenSize.width - availableSize.width) / 2.0), sheetWidth: availableSize.width, sheetMinY: sheetMinY + datePicker.frame.minY, reservedCorners: environment.reservedCorners).right
                }
                datePicker.headerTrailingInset = headerTrailingInset
            }
            
            if self.isPickingTime, let timeValueFrame {
                let _ = self.timePicker.update(
                    transition: transition,
                    component: AnyComponent(
                        MenuComponent(
                            theme: environment.theme,
                            strings: strings,
                            usesOldDesign: self.usesOldDesign,
                            sourceFrame: timeValueFrame,
                            component: AnyComponent(TimeMenuComponent(
                                theme: environment.theme,
                                dateTimeFormat: environment.dateTimeFormat,
                                value: self.date ?? Date(),
                                valueUpdated: { [weak self] value in
                                    guard let self else {
                                        return
                                    }
                                    var date = value
                                    if let minDate = self.minDate, date < minDate {
                                        let timeZone = TimeZone(secondsFromGMT: 0)!
                                        var calendar = Calendar(identifier: .gregorian)
                                        calendar.timeZone = timeZone
                                        if let nextDayDate = calendar.date(byAdding: .day, value: 1, to: date) {
                                            date = nextDayDate
                                        }
                                    }
                                    self.date = date
                                    self.datePicker?.date = date
                                    self.state?.updated()
                                }
                            )),
                            dismiss: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.isPickingTime = false
                                self.state?.updated()
                            }
                        )
                    ),
                    environment: {
                    },
                    containerSize: contentSize
                )
                let timePickerFrame = CGRect(origin: .zero, size: contentSize)
                if let timePickerView = self.timePicker.view as? MenuComponent.View {
                    if timePickerView.superview == nil {
                        self.addSubview(timePickerView)
                        
                        timePickerView.animateIn()
                    }
                    transition.setFrame(view: timePickerView, frame: timePickerFrame)
                }
            } else if let timePicker = self.timePicker.view as? MenuComponent.View, timePicker.superview != nil {
                self.timePicker = ComponentView()
                timePicker.animateOut(completion: {
                    timePicker.removeFromSuperview()
                })
            }
            
            if self.isPickingRepeatPeriod {
                let _ = self.repeatPicker.update(
                    transition: transition,
                    component: AnyComponent(
                        MenuComponent(
                            theme: environment.theme,
                            strings: strings,
                            usesOldDesign: self.usesOldDesign,
                            sourceFrame: repeatValueFrame,
                            component: AnyComponent(RepeatMenuComponent(
                                theme: environment.theme,
                                strings: strings,
                                usesOldDesign: self.usesOldDesign,
                                value: self.repeatPeriod,
                                valueUpdated: { [weak self] value in
                                    guard let self, let component = self.component, let environment = self.environment else {
                                        return
                                    }
                                    self.isPickingRepeatPeriod = false
                                    if component.context.isPremium {
                                        self.repeatPeriod = value
                                    } else {
                                        var text = strings.ScheduleMessage_PremiumRequired_Text
                                        let pattern = #"\*\*(.*?)\*\*"#
                                        if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                                            let range = NSRange(text.startIndex..<text.endIndex, in: text)
                                            text = regex.stringByReplacingMatches(
                                                in: text,
                                                options: [],
                                                range: range,
                                                withTemplate: "[$1]()"
                                            )
                                        }
                                        let toastController = UndoOverlayController(
                                            presentationData: component.context.sharedContext.currentPresentationData.with { $0 },
                                            content: .premiumPaywall(
                                                title: strings.ScheduleMessage_PremiumRequired_Title,
                                                text: text,
                                                customUndoText: nil,
                                                timeout: nil,
                                                linkAction: nil
                                            ),
                                            elevatedLayout: false,
                                            action: { [weak environment] action in
                                                if case .info = action {
                                                    let controller = component.context.sharedContext.makePremiumIntroController(context: component.context, source: .nameColor, forceDark: false, dismissed: nil)
                                                    environment?.controller()?.push(controller)
                                                }
                                                return true
                                            }
                                        )
                                        environment.controller()?.present(toastController, in: .current)
                                    }
                                    self.state?.updated()
                                }
                            )),
                            dismiss: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.isPickingRepeatPeriod = false
                                self.state?.updated()
                            }
                        )
                    ),
                    environment: {
                    },
                    containerSize: contentSize
                )
                let repeatPickerFrame = CGRect(origin: .zero, size: contentSize)
                if let repeatPickerView = self.repeatPicker.view as? MenuComponent.View {
                    if repeatPickerView.superview == nil {
                        self.addSubview(repeatPickerView)
                        
                        repeatPickerView.animateIn()
                    }
                    transition.setFrame(view: repeatPickerView, frame: repeatPickerFrame)
                }
            } else if let repeatPicker = self.repeatPicker.view as? MenuComponent.View, repeatPicker.superview != nil {
                self.repeatPicker = ComponentView()
                repeatPicker.animateOut(completion: {
                    repeatPicker.removeFromSuperview()
                })
            }
            
            component.externalState.repeatValueFrame = repeatValueFrame
            
            let barButtonSize = CGSize(width: 44.0, height: 44.0)
            let cancelSize: CGSize
            if self.usesOldDesign {
                cancelSize = self.cancel.update(
                    transition: transition,
                    component: AnyComponent(
                        PlainButtonComponent(
                            content: AnyComponent(
                                Text(text: strings.Common_Cancel, font: Font.regular(17.0), color: environment.theme.actionSheet.controlAccentColor)
                            ),
                            action: { [weak self] in
                                guard let self, let component = self.component else {
                                    return
                                }
                                component.dismiss()
                            },
                            accessibility: ComponentAccessibility(label: strings.Common_Cancel)
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width / 3.0, height: 44.0)
                )
            } else {
                cancelSize = self.cancel.update(
                    transition: transition,
                    component: AnyComponent(
                        GlassBarButtonComponent(
                            size: barButtonSize,
                            backgroundColor: nil,
                            isDark: environment.theme.overallDarkAppearance,
                            state: .glass,
                            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                                BundleIconComponent(
                                    name: "Navigation/Close",
                                    tintColor: environment.theme.chat.inputPanel.panelControlColor
                                )
                            )),
                            action: { [weak self] _ in
                                guard let self, let component = self.component else {
                                    return
                                }
                                component.dismiss()
                            }
                        )
                    ),
                    environment: {},
                    containerSize: barButtonSize
                )
            }
            let cancelFrame: CGRect
            if self.usesOldDesign, let titleView = self.title.view {
                // 12.0: the Cancel label shares the title's line.
                cancelFrame = CGRect(origin: CGPoint(x: 16.0, y: floorToScreenPixels(titleView.frame.midY - cancelSize.height / 2.0)), size: cancelSize)
            } else {
                cancelFrame = CGRect(origin: CGPoint(x: 16.0, y: 16.0), size: cancelSize)
            }
            if let cancelView = self.cancel.view {
                if cancelView.superview == nil {
                    self.addSubview(cancelView)
                }
                transition.setFrame(view: cancelView, frame: cancelFrame)
            }
            
            switch component.mode {
            case .scheduledMessages, .reminders:
                let silentIcon = AnyComponent(
                    LottieAnimationComponent(
                        animation: LottieAnimationComponent.AnimationItem(
                            name: self.isSilentPosting ? "NavigationMuteOn" : "NavigationMuteOff",
                            mode: !transition.animation.isImmediate ? .animating(loop: false) : .still(position: .end),
                            range: nil,
                            waitForCompletion: false
                        ),
                        colors: ["__allcolors__": self.usesOldDesign ? environment.theme.actionSheet.controlAccentColor : environment.theme.chat.inputPanel.panelControlColor],
                        size: CGSize(width: 30.0, height: 30.0)
                    )
                )
                let silentSize: CGSize
                if self.usesOldDesign {
                    silentSize = self.silent.update(
                        transition: transition,
                        component: AnyComponent(
                            PlainButtonComponent(
                                content: silentIcon,
                                minSize: barButtonSize,
                                action: { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.isSilentPosting = !self.isSilentPosting
                                    self.state?.updated(transition: .easeInOut(duration: 0.2))
                                    
                                    self.presentSilentPostingTooltip()
                                },
                                accessibility: ComponentAccessibility(label: strings.Conversation_SendMessage_SendSilently, value: self.isSilentPosting ? strings.VoiceOver_Common_On : strings.VoiceOver_Common_Off)
                            )
                        ),
                        environment: {},
                        containerSize: barButtonSize
                    )
                } else {
                    silentSize = self.silent.update(
                        transition: transition,
                        component: AnyComponent(
                            GlassBarButtonComponent(
                                size: barButtonSize,
                                backgroundColor: nil,
                                isDark: environment.theme.overallDarkAppearance,
                                state: .glass,
                                component: AnyComponentWithIdentity(id: "silent", component: silentIcon),
                                action: { [weak self] _ in
                                    guard let self else {
                                        return
                                    }
                                    self.isSilentPosting = !self.isSilentPosting
                                    self.state?.updated(transition: .easeInOut(duration: 0.2))
                                    
                                    self.presentSilentPostingTooltip()
                                },
                                accessibility: ComponentAccessibility(label: strings.Conversation_SendMessage_SendSilently, value: self.isSilentPosting ? strings.VoiceOver_Common_On : strings.VoiceOver_Common_Off)
                            )
                        ),
                        environment: {},
                        containerSize: barButtonSize
                    )
                }
                // A tall sheet rises beside the status corner (iPhone Duo, folded portrait: 84x170 at the top right): the
                // button keeps clear of it. The sheet is bottom-anchored and centred, its top `contentHeight` (and the glass
                // inset) up. In landscape the sheet keeps to the band beside the strip, where its environment has no side
                // insets, and needs nothing.
                var sheetCornerRightInset: CGFloat = 0.0
                if environment.safeInsets.left > 0.0 || environment.safeInsets.right > 0.0 || environment.navigationBarTrailingButtonsInset > 0.0 {
                    sheetCornerRightInset = sheetHeaderCornerInsets(containerWidth: component.screenSize.width, sheetMinX: floorToScreenPixels((component.screenSize.width - availableSize.width) / 2.0), sheetWidth: availableSize.width, sheetMinY: component.screenSize.height - contentHeight - 6.0, reservedCorners: environment.reservedCorners).right
                }
                var silentFrame = CGRect(origin: CGPoint(x: availableSize.width - 16.0 - sheetCornerRightInset - silentSize.width, y: 16.0), size: silentSize)
                if self.usesOldDesign, let titleView = self.title.view {
                    silentFrame.origin.x += 6.0
                    silentFrame.origin.y = floorToScreenPixels(titleView.frame.midY - silentSize.height / 2.0)
                }
                if sheetCornerRightInset > 0.0, let titleView = self.title.view {
                    // The title stays between Cancel and the moved button (a long localized title would reach it).
                    let titleMinX = (self.cancel.view?.frame.maxX ?? 60.0) + 8.0
                    let titleOrigin = CGPoint(x: horizontallyCenteredOrigin(width: titleView.bounds.width, containerWidth: availableSize.width, minX: titleMinX, maxX: silentFrame.minX - 8.0), y: titleView.frame.minY)
                    transition.setFrame(view: titleView, frame: CGRect(origin: titleOrigin, size: titleView.bounds.size))
                }
                if let silentView = self.silent.view {
                    if silentView.superview == nil {
                        self.addSubview(silentView)
                    }
                    transition.setFrame(view: silentView, frame: silentFrame)
                }
            default:
                break
            }
            
            return contentSize
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class ChatScheduleTimeScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let mode: ChatScheduleTimeScreen.Mode
    let currentTime: Int32?
    let currentRepeatPeriod: Int32?
    let suggestedTime: Int32?
    let minimalTime: Int32?
    let silentPosting: Bool
    
    init(
        context: AccountContext,
        mode: ChatScheduleTimeScreen.Mode,
        currentTime: Int32?,
        currentRepeatPeriod: Int32?,
        suggestedTime: Int32?,
        minimalTime: Int32?,
        silentPosting: Bool
    ) {
        self.context = context
        self.mode = mode
        self.currentTime = currentTime
        self.currentRepeatPeriod = currentRepeatPeriod
        self.suggestedTime = suggestedTime
        self.minimalTime = minimalTime
        self.silentPosting = silentPosting
    }
    
    static func ==(lhs: ChatScheduleTimeScreenComponent, rhs: ChatScheduleTimeScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.mode != rhs.mode {
            return false
        }
        if lhs.currentTime != rhs.currentTime {
            return false
        }
        if lhs.currentRepeatPeriod != rhs.currentRepeatPeriod {
            return false
        }
        if lhs.minimalTime != rhs.minimalTime {
            return false
        }
        if lhs.silentPosting != rhs.silentPosting {
            return false
        }
        return true
    }
    
    final class View: UIView {
        private let sheet = ComponentView<(ViewControllerComponentContainer.Environment, SheetComponentEnvironment)>()
        private let sheetAnimateOut = ActionSlot<Action<Void>>()
        private let sheetExternalState = SheetComponent<EnvironmentType>.ExternalState()
        private let contentExternalState = ChatScheduleTimeSheetContentComponent.ExternalState()
        
        private var component: ChatScheduleTimeScreenComponent?
        private var environment: EnvironmentType?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: ChatScheduleTimeScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            let environment = environment[ViewControllerComponentContainer.Environment.self].value
            self.environment = environment
            
            let sheetEnvironment = SheetComponentEnvironment(
                metrics: environment.metrics,
                deviceMetrics: environment.deviceMetrics,
                isDisplaying: environment.isVisible,
                isCentered: environment.presentsFloatingPanels,
                hasInputHeight: !environment.inputHeight.isZero,
                regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                dismiss: { [weak self] _ in
                    guard let self, let environment = self.environment else {
                        return
                    }
                    self.sheetAnimateOut.invoke(Action { _ in
                        if let controller = environment.controller() {
                            controller.dismiss(completion: nil)
                        }
                    })
                }
            )
            let _ = self.sheet.update(
                transition: transition,
                component: AnyComponent(SheetComponent(
                    content: AnyComponent(ChatScheduleTimeSheetContentComponent(
                        context: component.context,
                        mode: component.mode,
                        currentTime: component.currentTime,
                        currentRepeatPeriod: component.currentRepeatPeriod,
                        suggestedTime: component.suggestedTime,
                        minimalTime: component.minimalTime,
                        silentPosting: component.silentPosting,
                        screenSize: availableSize,
                        externalState: self.contentExternalState,
                        dismiss: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.sheetAnimateOut.invoke(Action { _ in
                                if let controller = environment.controller() {
                                    controller.dismiss(completion: nil)
                                }
                            })
                        }
                    )),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    followContentSizeChanges: true,
                    externalState: self.sheetExternalState,
                    animateOut: self.sheetAnimateOut
                )),
                environment: {
                    environment
                    sheetEnvironment
                },
                containerSize: availableSize
            )
            if let sheetView = self.sheet.view {
                if sheetView.superview == nil {
                    self.addSubview(sheetView)
                }
                transition.setFrame(view: sheetView, frame: CGRect(origin: CGPoint(), size: availableSize))
            }
            
            if let controller = environment.controller(), !controller.automaticallyControlPresentationContextLayout {
                let sideInset: CGFloat = 20.0
                let bottomInset: CGFloat = self.sheetExternalState.contentHeight - self.contentExternalState.repeatValueFrame.minY + 14.0

                let layout = ContainerViewLayout(
                    size: availableSize,
                    metrics: environment.metrics,
                    deviceMetrics: environment.deviceMetrics,
                    intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0),
                    safeInsets: UIEdgeInsets(top: 0.0, left: max(sideInset, environment.safeInsets.left), bottom: 0.0, right: max(sideInset, environment.safeInsets.right)),
                    reservedCorners: environment.reservedCorners,
                    division: nil,
                    additionalInsets: .zero,
                    statusBarHeight: environment.fullStatusBarHeight,
                    inputHeight: nil,
                    inputHeightIsInteractivellyChanging: false,
                    inVoiceOver: false,
                    presentedInFormSheet: false
                )
                controller.presentationContext.containerLayoutUpdated(layout, transition: transition.containedViewLayoutTransition)
            }
            
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<ViewControllerComponentContainer.Environment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public class ChatScheduleTimeScreen: ViewControllerComponentContainer {
    public enum Mode: Equatable {
        case scheduledMessages(peerId: EnginePeer.Id, sendWhenOnlineAvailable: Bool)
        case reminders
        case format
        case poll
        case search
    }
    
    public struct Result {
        public let time: Int32
        public let repeatPeriod: Int32?
        public let silentPosting: Bool
        
        public init(time: Int32, repeatPeriod: Int32?, silentPosting: Bool = false) {
            self.time = time
            self.repeatPeriod = repeatPeriod
            self.silentPosting = silentPosting
        }
    }
    
    fileprivate let completion: (Result) -> Void
    
    public init(
        context: AccountContext,
        mode: Mode,
        currentTime: Int32?,
        currentRepeatPeriod: Int32? = nil,
        suggestedTime: Int32? = nil,
        minimalTime: Int32? = nil,
        silentPosting: Bool = false,
        isDark: Bool,
        completion: @escaping (Result) -> Void
    ) {
        self.completion = completion
        
        super.init(context: context, component: ChatScheduleTimeScreenComponent(
            context: context,
            mode: mode,
            currentTime: currentTime,
            currentRepeatPeriod: currentRepeatPeriod,
            suggestedTime: suggestedTime,
            minimalTime: minimalTime,
            silentPosting: silentPosting
        ), navigationBarAppearance: .none, theme: isDark ? .dark : .default)
        
        self.statusBar.statusBarStyle = .Ignore
        self.navigationPresentation = .flatModal
        self.blocksBackgroundWhenInOverlay = true
        
        self.automaticallyControlPresentationContextLayout = false
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
    }
    
    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        self.view.disablesInteractiveModalDismiss = true
    }
}

private final class ButtonContentComponent: Component {
    let theme: PresentationTheme
    let text: String
    let isActive: Bool
    let isLocked: Bool
    
    init(
        theme: PresentationTheme,
        text: String,
        isActive: Bool,
        isLocked: Bool
    ) {
        self.theme = theme
        self.text = text
        self.isActive = isActive
        self.isLocked = isLocked
    }

    static func ==(lhs: ButtonContentComponent, rhs: ButtonContentComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.isActive != rhs.isActive {
            return false
        }
        if lhs.isLocked != rhs.isLocked {
            return false
        }
        return true
    }

    final class View: UIView {
        private var component: ButtonContentComponent?
        private weak var componentState: EmptyComponentState?
        
        private let backgroundLayer = SimpleLayer()
        private let title = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
                
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.layer.addSublayer(self.backgroundLayer)
            self.backgroundLayer.masksToBounds = true
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
                
        func update(component: ButtonContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.componentState = state
                        
            let backgroundColor: UIColor = component.isActive ? component.theme.actionSheet.controlAccentColor.withMultipliedAlpha(0.1) : component.theme.actionSheet.primaryTextColor.withMultipliedAlpha(0.07)
            let textColor: UIColor = component.isActive ? component.theme.actionSheet.controlAccentColor : component.theme.actionSheet.primaryTextColor
            
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    Text(text: component.text, font: Font.regular(17.0), color: textColor)
                ),
                environment: {},
                containerSize: availableSize
            )
            
            var totalWidth = titleSize.width
            
            var iconSize = CGSize()
            if component.isLocked {
                iconSize = self.icon.update(
                    transition: .immediate,
                    component: AnyComponent(
                        BundleIconComponent(
                            name: "Media Grid/Lock",
                            tintColor: textColor
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: 44.0, height: 44.0)
                )
                totalWidth += iconSize.width + 2.0
            }
            
            let padding: CGFloat = 12.0
            let size = CGSize(width: totalWidth + padding * 2.0, height: 36.0)
                                    
            let titleFrame = CGRect(origin: CGPoint(x: padding, y: floorToScreenPixels((size.height - titleSize.height) / 2.0)), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: titleFrame)
            }
            
            let iconFrame = CGRect(origin: CGPoint(x: size.width - padding - iconSize.width, y: floorToScreenPixels((size.height - iconSize.height) / 2.0)), size: iconSize)
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    self.addSubview(iconView)
                }
                transition.setFrame(view: iconView, frame: iconFrame)
            }
            
            self.backgroundLayer.backgroundColor = backgroundColor.cgColor
            transition.setFrame(layer: self.backgroundLayer, frame: CGRect(origin: .zero, size: size))
            self.backgroundLayer.cornerRadius = size.height / 2.0
                        
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}



private final class MenuComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    /// Old Design: the 12.0 context menu's blurred plate (radius 14, shadow) and its spring in, scale out.
    let usesOldDesign: Bool
    let sourceFrame: CGRect
    let component: AnyComponent<Empty>
    let dismiss: () -> Void

    init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        usesOldDesign: Bool,
        sourceFrame: CGRect,
        component: AnyComponent<Empty>,
        dismiss: @escaping () -> Void
    ) {
        self.theme = theme
        self.strings = strings
        self.usesOldDesign = usesOldDesign
        self.sourceFrame = sourceFrame
        self.component = component
        self.dismiss = dismiss
    }

    public static func ==(lhs: MenuComponent, rhs: MenuComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.usesOldDesign != rhs.usesOldDesign {
            return false
        }
        if lhs.sourceFrame != rhs.sourceFrame {
            return false
        }
        if lhs.component != rhs.component {
            return false
        }
        return true
    }

    public final class View: UIView {
        private let buttonView: UIButton
        private let containerView: GlassBackgroundContainerView
        private let backgroundView: GlassBackgroundView
        private var componentView: ComponentView<Empty>?
        
        // Old Design: the 12.0 context menu, a blurred `contextMenu.backgroundColor` plate with its shadow image.
        private var legacyContainerView: UIView?
        private var legacyShadowView: UIImageView?
        private var legacyBackgroundView: BlurredBackgroundView?
        private var legacyClippingView: UIView?
        
        private var component: MenuComponent?
        
        public override init(frame: CGRect) {
            self.buttonView = UIButton()
            self.containerView = GlassBackgroundContainerView()
            self.backgroundView = GlassBackgroundView()
            
            super.init(frame: frame)
            
            self.addSubview(self.buttonView)
            self.addSubview(self.containerView)
            self.containerView.contentView.addSubview(self.backgroundView)
            
            self.buttonView.addTarget(self, action: #selector(self.tapped), for: .touchUpInside)
        }
        
        public required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc func tapped() {
            if let component = self.component {
                component.dismiss()
            }
        }
        
        /// Where the 12.0 menu grows from: the edge nearest the source, centred on it horizontally.
        private func legacyAnimationOffset(container: UIView, sourceFrame: CGRect) -> CGPoint {
            let frame = container.frame
            let direction: CGFloat = sourceFrame.midY > frame.midY ? 1.0 : -1.0
            return CGPoint(x: sourceFrame.midX - frame.midX, y: direction * frame.height / 2.0)
        }
        
        func animateIn() {
            guard let component = self.component else {
                return
            }
            if let container = self.legacyContainerView {
                // `ContextControllerExtractedPresentationNode.animateIn` (12.0): a fast fade and a 0.42s spring from the
                // source edge, scale 0.01 to 1.
                let duration: Double = 0.42
                let springDamping: CGFloat = 104.0
                let offset = self.legacyAnimationOffset(container: container, sourceFrame: component.sourceFrame)
                container.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.05)
                container.layer.animateSpring(from: 0.01 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: duration, delay: 0.0, initialVelocity: 0.0, damping: springDamping, additive: false)
                container.layer.animateSpring(from: NSValue(cgPoint: offset), to: NSValue(cgPoint: CGPoint()), keyPath: "position", duration: duration, delay: 0.0, initialVelocity: 0.0, damping: springDamping, additive: true)
                
                UIAccessibility.post(notification: .screenChanged, argument: self.componentView?.view)
                return
            }
            let transition = ComponentTransition.spring(duration: 0.3)
            transition.animatePosition(view: self.backgroundView, from: component.sourceFrame.center, to: self.backgroundView.center)
            transition.animateScale(view: self.backgroundView, from: 0.2, to: 1.0)
            self.containerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
            
            UIAccessibility.post(notification: .screenChanged, argument: self.componentView?.view)
        }
        
        public func animateOut(completion: (() -> Void)? = nil) {
            guard let component = self.component else {
                return
            }
            
            // The menu leaves VoiceOver at once, while it animates out.
            self.accessibilityViewIsModal = false
            self.accessibilityElementsHidden = true
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
            
            if let container = self.legacyContainerView {
                // `ContextControllerExtractedPresentationNode.animateOut` (12.0): 0.2s ease-in-out back into the source edge.
                let duration: Double = 0.2
                let timingFunction = CAMediaTimingFunctionName.easeInEaseOut.rawValue
                let offset = self.legacyAnimationOffset(container: container, sourceFrame: component.sourceFrame)
                self.buttonView.isUserInteractionEnabled = false
                container.isUserInteractionEnabled = false
                container.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false)
                container.layer.animate(from: 1.0 as NSNumber, to: 0.01 as NSNumber, keyPath: "transform.scale", timingFunction: timingFunction, duration: duration, delay: 0.0, removeOnCompletion: false, completion: { _ in
                    completion?()
                })
                container.layer.animate(from: NSValue(cgPoint: CGPoint()), to: NSValue(cgPoint: offset), keyPath: "position", timingFunction: timingFunction, duration: duration, delay: 0.0, removeOnCompletion: false, additive: true)
                return
            }
            
            let transition = ComponentTransition.spring(duration: 0.3)
            transition.setPosition(view: self.backgroundView, position: component.sourceFrame.center)
            transition.setScale(view: self.backgroundView, scale: 0.2)
            self.containerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { _ in
                completion?()
            })
        }
                
        public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let menuFrame = self.legacyContainerView?.frame ?? self.backgroundView.frame
            if !menuFrame.contains(point) && self.buttonView.frame.contains(point) {
                return self.buttonView
            }
            return super.hitTest(point, with: event)
        }
        
        func update(component: MenuComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            var componentView: ComponentView<Empty>
            var componentTransition = transition
            if let current = self.componentView {
                componentView = current
            } else {
                componentTransition = .immediate
                componentView = ComponentView()
                self.componentView = componentView
            }
            
            let componentSize = componentView.update(
                transition: componentTransition,
                component: component.component,
                environment: {},
                containerSize: availableSize
            )
            let backgroundFrame = CGRect(origin: CGPoint(x: component.sourceFrame.maxX - componentSize.width, y: component.sourceFrame.minY - componentSize.height - 20.0), size: componentSize)
            
            if component.usesOldDesign {
                let container: UIView
                let shadowView: UIImageView
                let blurView: BlurredBackgroundView
                let clippingView: UIView
                if let current = self.legacyContainerView, let currentShadow = self.legacyShadowView, let currentBlur = self.legacyBackgroundView, let currentClipping = self.legacyClippingView {
                    container = current
                    shadowView = currentShadow
                    blurView = currentBlur
                    clippingView = currentClipping
                } else {
                    // The glass pieces are never shown here.
                    self.containerView.isHidden = true
                    
                    container = UIView()
                    shadowView = UIImageView(image: UIImage(bundleImageName: "Components/Context Menu/Shadow")?.stretchableImage(withLeftCapWidth: 60, topCapHeight: 48))
                    blurView = BlurredBackgroundView(color: nil, enableBlur: true)
                    clippingView = UIView()
                    clippingView.clipsToBounds = true
                    clippingView.layer.cornerRadius = 14.0
                    if #available(iOS 13.0, *) {
                        clippingView.layer.cornerCurve = .continuous
                    }
                    container.addSubview(shadowView)
                    container.addSubview(clippingView)
                    clippingView.addSubview(blurView)
                    self.addSubview(container)
                    
                    self.legacyContainerView = container
                    self.legacyShadowView = shadowView
                    self.legacyBackgroundView = blurView
                    self.legacyClippingView = clippingView
                }
                // The frame is set through bounds and center, so the scale animations keep it.
                container.bounds = CGRect(origin: .zero, size: backgroundFrame.size)
                container.center = backgroundFrame.center
                shadowView.frame = CGRect(origin: .zero, size: backgroundFrame.size).insetBy(dx: -30.0, dy: -30.0)
                clippingView.frame = CGRect(origin: .zero, size: backgroundFrame.size)
                blurView.frame = clippingView.bounds
                blurView.updateColor(color: component.theme.contextMenu.backgroundColor, enableBlur: true, forceKeepBlur: true, transition: .immediate)
                blurView.update(size: backgroundFrame.size, transition: .immediate)
                
                if let view = componentView.view {
                    if view.superview == nil {
                        clippingView.addSubview(view)
                    }
                    componentTransition.setFrame(view: view, frame: CGRect(origin: .zero, size: componentSize))
                }
                
                self.buttonView.frame = CGRect(origin: .zero, size: availableSize)
                self.buttonView.accessibilityLabel = component.strings.VoiceOver_DismissContextMenu
                self.accessibilityViewIsModal = true
                
                return availableSize
            }
            
            if let view = componentView.view {
                if view.superview == nil {
                    self.backgroundView.contentView.addSubview(view)
                }
                componentTransition.setFrame(view: view, frame: CGRect(origin: .zero, size: componentSize))
            }
            
            self.backgroundView.update(size: backgroundFrame.size, cornerRadius: 30.0, isDark: component.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: transition)
            self.backgroundView.frame = backgroundFrame
            
            self.containerView.frame = CGRect(origin: .zero, size: availableSize)
            self.containerView.update(size: availableSize, isDark: component.theme.overallDarkAppearance, transition: transition)
            
            self.buttonView.frame = CGRect(origin: .zero, size: availableSize)
            // The backdrop dismisses the menu; while shown, the menu is all VoiceOver reaches of the sheet.
            self.buttonView.accessibilityLabel = component.strings.VoiceOver_DismissContextMenu
            self.accessibilityViewIsModal = true
            
            return availableSize
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class MenuButtonComponent: Component {
    let theme: PresentationTheme
    let text: String
    let isSelected: Bool
    let width: CGFloat?
    /// Old Design: a 12.0 context menu row, highlighted edge to edge.
    let usesOldDesign: Bool
    let action: () -> Void
    
    init(
        theme: PresentationTheme,
        text: String,
        isSelected: Bool,
        width: CGFloat?,
        usesOldDesign: Bool = false,
        action: @escaping () -> Void
    ) {
        self.theme = theme
        self.text = text
        self.isSelected = isSelected
        self.width = width
        self.usesOldDesign = usesOldDesign
        self.action = action
    }

    static func ==(lhs: MenuButtonComponent, rhs: MenuButtonComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.isSelected != rhs.isSelected {
            return false
        }
        if lhs.width != rhs.width {
            return false
        }
        if lhs.usesOldDesign != rhs.usesOldDesign {
            return false
        }
        return true
    }

    final class View: UIView {
        private var component: MenuButtonComponent?
        private weak var componentState: EmptyComponentState?
        
        private let selectionLayer = SimpleLayer()
        private let title = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
        private let button = HighlightTrackingButton()
                
        override init(frame: CGRect) {
            super.init(frame: frame)
                        
            self.layer.addSublayer(self.selectionLayer)
            self.selectionLayer.masksToBounds = true
            self.selectionLayer.opacity = 0.0
            
            self.button.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
            
            self.button.highligthedChanged = { [weak self] highlighted in
                if let self {
                    if highlighted {
                        self.selectionLayer.opacity = 1.0
                        self.selectionLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    } else {
                        self.selectionLayer.opacity = 0.0
                        self.selectionLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                    }
                }
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func buttonPressed() {
            if let component = self.component {
                component.action()
            }
        }
                
        func update(component: MenuButtonComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.componentState = state
            
            let leftInset: CGFloat = 60.0
            let rightInset: CGFloat = 40.0
                        
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    Text(text: component.text, font: Font.regular(17.0), color: component.theme.contextMenu.primaryColor)
                ),
                environment: {},
                containerSize: availableSize
            )
            let titleFrame = CGRect(origin: CGPoint(x: 60.0, y: floorToScreenPixels((availableSize.height - titleSize.height) / 2.0)), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                titleView.frame = titleFrame
            }
            
            let size = CGSize(width: component.width ?? (leftInset + rightInset + titleSize.width), height: availableSize.height)
            
            if component.isSelected {
                let iconSize = self.icon.update(
                    transition: .immediate,
                    component: AnyComponent(
                        BundleIconComponent(
                            name: "Media Gallery/Check",
                            tintColor: component.theme.contextMenu.primaryColor
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: 44.0, height: 44.0)
                )
                let iconFrame = CGRect(origin: CGPoint(x: 25.0, y: floorToScreenPixels((size.height - iconSize.height) / 2.0)), size: iconSize)
                if let iconView = self.icon.view {
                    if iconView.superview == nil {
                        self.addSubview(iconView)
                    }
                    iconView.frame = iconFrame
                }
            }
            
            if component.usesOldDesign {
                self.selectionLayer.backgroundColor = component.theme.contextMenu.itemHighlightedBackgroundColor.cgColor
                transition.setFrame(layer: self.selectionLayer, frame: CGRect(origin: .zero, size: size))
                self.selectionLayer.cornerRadius = 0.0
            } else {
                self.selectionLayer.backgroundColor = component.theme.contextMenu.itemHighlightedBackgroundColor.withMultipliedAlpha(0.5).cgColor
                transition.setFrame(layer: self.selectionLayer, frame: CGRect(origin: .zero, size: size).insetBy(dx: 10.0, dy: 0.0))
                self.selectionLayer.cornerRadius = size.height / 2.0
            }
                       
            if self.button.superview == nil {
                self.addSubview(self.button)
            }
            self.button.frame = CGRect(origin: .zero, size: size)
            self.button.accessibilityLabel = component.text
            self.button.accessibilityTraits = component.isSelected ? [.button, .selected] : .button
            
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class RepeatMenuComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    /// Old Design: rows and the group separator of a 12.0 context menu (44pt rows, an 8pt band, no inner padding).
    let usesOldDesign: Bool
    let value: Int32?
    let valueUpdated: (Int32?) -> Void
    
    init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        usesOldDesign: Bool = false,
        value: Int32?,
        valueUpdated: @escaping (Int32?) -> Void
    ) {
        self.theme = theme
        self.strings = strings
        self.usesOldDesign = usesOldDesign
        self.value = value
        self.valueUpdated = valueUpdated
    }

    public static func ==(lhs: RepeatMenuComponent, rhs: RepeatMenuComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.usesOldDesign != rhs.usesOldDesign {
            return false
        }
        if lhs.value != rhs.value {
            return false
        }
        return true
    }

    public final class View: UIView {
        private let backgroundView: GlassBackgroundView
        private let never = ComponentView<Empty>()
        private let separator = SimpleLayer()
        private var itemViews: [Int32: ComponentView<Empty>] = [:]
        
        private var component: RepeatMenuComponent?
        
        private let values: [Int32] = [
            86400,
            7 * 86400,
            14 * 86400,
            30 * 86400,
            91 * 86400,
            182 * 86400,
            365 * 86400
        ]
        
        private var width: CGFloat?
        
        public override init(frame: CGRect) {
            self.backgroundView = GlassBackgroundView()
            
            super.init(frame: frame)
            
            self.addSubview(self.backgroundView)
            self.layer.addSublayer(self.separator)
        }
        
        public required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
                
        func update(component: RepeatMenuComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            let sideInset: CGFloat = 18.0
            let itemHeight: CGFloat = component.usesOldDesign ? 44.0 : 40.0
            let topInset: CGFloat = component.usesOldDesign ? 0.0 : 12.0
            let separatorHeight: CGFloat = component.usesOldDesign ? 8.0 : 20.0
            let bottomInset: CGFloat = component.usesOldDesign ? 0.0 : 8.0
            
            let neverSize = self.never.update(
                transition: transition,
                component: AnyComponent(
                    MenuButtonComponent(
                        theme: component.theme,
                        text: component.strings.ScheduleMessage_RepeatPeriod_Never,
                        isSelected: component.value == nil,
                        width: self.width,
                        usesOldDesign: component.usesOldDesign,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.component?.valueUpdated(nil)
                        }
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableSize.width, height: itemHeight)
            )
            let neverFrame = CGRect(origin: CGPoint(x: 0.0, y: topInset), size: neverSize)
            if let neverView = self.never.view {
                if neverView.superview == nil {
                    self.addSubview(neverView)
                }
                transition.setFrame(view: neverView, frame: neverFrame)
            }
            
            var maxWidth: CGFloat = 0.0
            var originY: CGFloat = neverFrame.maxY + separatorHeight
            for value in self.values {
                let itemView: ComponentView<Empty>
                if let current = self.itemViews[value] {
                    itemView = current
                } else {
                    itemView = ComponentView()
                    self.itemViews[value] = itemView
                }
                
                let repeatString: String
                switch value {
                case 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_Daily
                case 7 * 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_Weekly
                case 14 * 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_Biweekly
                case 30 * 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_Monthly
                case 91 * 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_3Months
                case 182 * 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_6Months
                case 365 * 86400:
                    repeatString = component.strings.ScheduleMessage_RepeatPeriod_Yearly
                default:
                    repeatString = "\(value)s"
                }
                
                let itemSize = itemView.update(
                    transition: transition,
                    component: AnyComponent(
                        MenuButtonComponent(
                            theme: component.theme,
                            text: repeatString,
                            isSelected: component.value == value,
                            width: self.width,
                            usesOldDesign: component.usesOldDesign,
                            action: { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.component?.valueUpdated(value)
                            }
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: itemHeight)
                )
                maxWidth = max(maxWidth, itemSize.width)
                let itemFrame = CGRect(origin: CGPoint(x: 0.0, y: originY), size: itemSize)
                if let itemView = itemView.view {
                    if itemView.superview == nil {
                        self.addSubview(itemView)
                    }
                    transition.setFrame(view: itemView, frame: itemFrame)
                }
                originY += itemHeight
            }
            
            let size = CGSize(width: maxWidth, height: originY + bottomInset)
            
            if component.usesOldDesign {
                self.separator.backgroundColor = component.theme.contextMenu.sectionSeparatorColor.cgColor
                self.separator.frame = CGRect(origin: CGPoint(x: 0.0, y: neverFrame.maxY), size: CGSize(width: size.width, height: separatorHeight))
            } else {
                self.separator.backgroundColor = component.theme.contextMenu.primaryColor.withMultipliedAlpha(0.5).cgColor
                self.separator.frame = CGRect(origin: CGPoint(x: sideInset, y: 62.0), size: CGSize(width: size.width - sideInset * 2.0, height: UIScreenPixel))
            }
            
            if self.width == nil {
                self.width = maxWidth
                Queue.mainQueue().justDispatch {
                    state.updated()
                }
            }
                        
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The time of day to the second: hour, minute and second wheels (and AM/PM in a 12-hour format) on the
/// selected day. `UIDatePicker` has no seconds wheel, so the wheels are a `UIPickerView`.
private final class TimeMenuComponent: Component {
    let theme: PresentationTheme
    let dateTimeFormat: PresentationDateTimeFormat
    let value: Date
    let valueUpdated: (Date) -> Void

    init(
        theme: PresentationTheme,
        dateTimeFormat: PresentationDateTimeFormat,
        value: Date,
        valueUpdated: @escaping (Date) -> Void
    ) {
        self.theme = theme
        self.dateTimeFormat = dateTimeFormat
        self.value = value
        self.valueUpdated = valueUpdated
    }

    public static func == (lhs: TimeMenuComponent, rhs: TimeMenuComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.dateTimeFormat == rhs.dateTimeFormat && lhs.value == rhs.value
    }

    public final class View: UIView, UIPickerViewDataSource, UIPickerViewDelegate {
        private enum Wheel {
            case hour
            case minute
            case second
            case period
        }

        /// The hour, minute and second wheels wrap around: each repeats its values this many times, starting mid-way.
        private static let loopCount = 400

        private let picker = UIPickerView()
        private var component: TimeMenuComponent?
        private var wheels: [Wheel] = []
        private var uses12HourClock = false

        public override init(frame: CGRect) {
            super.init(frame: frame)

            self.picker.dataSource = self
            self.picker.delegate = self
            self.addSubview(self.picker)
        }

        public required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func valueCount(_ wheel: Wheel) -> Int {
            switch wheel {
            case .hour:
                return self.uses12HourClock ? 12 : 24
            case .minute, .second:
                return 60
            case .period:
                return 2
            }
        }

        private func wraps(_ wheel: Wheel) -> Bool {
            return wheel != .period
        }

        public func numberOfComponents(in pickerView: UIPickerView) -> Int {
            return self.wheels.count
        }

        public func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            let wheel = self.wheels[component]
            return self.valueCount(wheel) * (self.wraps(wheel) ? View.loopCount : 1)
        }

        public func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
            return self.wheels[component] == .period ? 64.0 : 56.0
        }

        public func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat {
            return 36.0
        }

        private func title(wheel: Wheel, value: Int) -> String {
            switch wheel {
            case .hour:
                if self.uses12HourClock {
                    return "\(value == 0 ? 12 : value)"
                } else {
                    return value < 10 ? "0\(value)" : "\(value)"
                }
            case .minute, .second:
                return value < 10 ? "0\(value)" : "\(value)"
            case .period:
                let formatter = DateFormatter()
                return value == 0 ? (formatter.amSymbol ?? "AM") : (formatter.pmSymbol ?? "PM")
            }
        }

        public func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
            let label = (view as? UILabel) ?? UILabel()
            let wheel = self.wheels[component]
            label.text = self.title(wheel: wheel, value: row % self.valueCount(wheel))
            label.font = UIFont.monospacedDigitSystemFont(ofSize: 22.0, weight: .regular)
            label.textColor = self.component?.theme.actionSheet.primaryTextColor ?? .label
            label.textAlignment = .center
            return label
        }

        public func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            guard let current = self.component else {
                return
            }
            var values: [Wheel: Int] = [:]
            for (index, wheel) in self.wheels.enumerated() {
                values[wheel] = pickerView.selectedRow(inComponent: index) % self.valueCount(wheel)
            }
            var hour = values[.hour] ?? 0
            if self.uses12HourClock && (values[.period] ?? 0) == 1 {
                hour += 12
            }
            let calendar = Calendar.current
            var components = calendar.dateComponents([.era, .year, .month, .day], from: current.value)
            components.hour = hour
            components.minute = values[.minute] ?? 0
            components.second = values[.second] ?? 0
            if let date = calendar.date(from: components) {
                current.valueUpdated(date)
            }
        }

        private func select(date: Date, animated: Bool) {
            let components = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let hour = components.hour ?? 0
            for (index, wheel) in self.wheels.enumerated() {
                let value: Int
                switch wheel {
                case .hour:
                    value = self.uses12HourClock ? hour % 12 : hour
                case .minute:
                    value = components.minute ?? 0
                case .second:
                    value = components.second ?? 0
                case .period:
                    value = hour >= 12 ? 1 : 0
                }
                let count = self.valueCount(wheel)
                let row: Int
                if self.wraps(wheel) {
                    // Keep the wheel's current lap so a small change does not spin it.
                    let currentRow = self.picker.selectedRow(inComponent: index)
                    let lap = currentRow >= 0 && currentRow < count * View.loopCount ? currentRow / count : View.loopCount / 2
                    row = lap * count + value
                } else {
                    row = value
                }
                if self.picker.selectedRow(inComponent: index) != row {
                    self.picker.selectRow(row, inComponent: index, animated: animated)
                }
            }
        }

        func update(component: TimeMenuComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let previous = self.component
            self.component = component

            let uses12HourClock = component.dateTimeFormat.timeFormat == .regular
            if previous == nil || previous?.theme !== component.theme || self.uses12HourClock != uses12HourClock {
                self.uses12HourClock = uses12HourClock
                self.wheels = uses12HourClock ? [.hour, .minute, .second, .period] : [.hour, .minute, .second]
                self.picker.reloadAllComponents()
                for index in 0 ..< self.wheels.count {
                    let wheel = self.wheels[index]
                    if self.wraps(wheel) {
                        self.picker.selectRow(View.loopCount / 2 * self.valueCount(wheel), inComponent: index, animated: false)
                    }
                }
                self.select(date: component.value, animated: false)
            } else if let previous, abs(previous.value.timeIntervalSince(component.value)) > 0.5 {
                self.select(date: component.value, animated: false)
            }

            var width: CGFloat = 0.0
            for wheel in self.wheels {
                width += wheel == .period ? 64.0 : 56.0
            }
            width += CGFloat(self.wheels.count) * 8.0 + 24.0
            let frame = CGRect(origin: .zero, size: CGSize(width: min(availableSize.width, width), height: 216.0))
            transition.setFrame(view: self.picker, frame: frame)

            return frame.size
        }
    }

    public func makeView() -> View {
        return View(frame: .zero)
    }

    public func update( view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// Patchgram: the time the field opens with, 24-hour, seconds only when there are any.
private func patchgramTypedTimeText(hour: Int, minute: Int, second: Int) -> String {
    if second != 0 {
        return String(format: "%02d:%02d:%02d", hour, minute, second)
    }
    return String(format: "%02d:%02d", hour, minute)
}

/// Patchgram: what the time field shows after an edit, or nil to refuse it. Digits only, at most 23:59:59: a colon
/// follows every second digit as it is typed, and a digit that no valid time continues with is refused. Erasing a
/// colon erases the digit before it.
private func patchgramMaskedTypedTime(previous: String, updated: String, isDeletion: Bool) -> String? {
    guard updated.allSatisfy({ ("0" ... "9").contains($0) || $0 == ":" }) else {
        return nil
    }
    var digits = updated.filter { ("0" ... "9").contains($0) }.map { Int(String($0))! }
    let previousDigitCount = previous.filter { ("0" ... "9").contains($0) }.count
    if isDeletion && digits.count == previousDigitCount && !digits.isEmpty {
        digits.removeLast()
    }
    guard digits.count <= 6 else {
        return nil
    }
    for (index, digit) in digits.enumerated() {
        switch index {
        case 0:
            if digit > 2 { return nil }
        case 1:
            if digits[0] == 2 && digit > 3 { return nil }
        case 2, 4:
            if digit > 5 { return nil }
        default:
            break
        }
    }
    var result = ""
    for (index, digit) in digits.enumerated() {
        if index == 2 || index == 4 {
            result.append(":")
        }
        result.append(String(digit))
    }
    if !isDeletion && (digits.count == 2 || digits.count == 4) {
        result.append(":")
    }
    return result
}

/// Patchgram: a time typed in the schedule sheet's time field. Accepts "14:30", "14:30:15", "1430", "930", "9",
/// "9.30" and an am/pm suffix ("9:30 pm", "9p"); on a 12-hour clock a time without one keeps the period shown.
private func patchgramParseTypedTime(_ text: String, uses12HourClock: Bool, currentHour: Int) -> (hour: Int, minute: Int, second: Int)? {
    var value = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    var isPm: Bool?
    let letters = value.filter { $0.isLetter }
    if !letters.isEmpty {
        if letters.hasPrefix("a") {
            isPm = false
        } else if letters.hasPrefix("p") {
            isPm = true
        } else {
            return nil
        }
        value = String(value.filter { !$0.isLetter })
    }
    let parts = value.split(whereSeparator: { ":.,- ".contains($0) }).map(String.init)
    var numbers: [Int] = []
    if parts.count == 1 {
        let digits = parts[0]
        guard digits.count <= 6, digits.allSatisfy({ ("0" ... "9").contains($0) }) else {
            return nil
        }
        let characters = Array(digits)
        let hourLength = digits.count % 2 == 1 ? 1 : 2
        guard let hour = Int(String(characters[0 ..< min(hourLength, characters.count)])) else {
            return nil
        }
        numbers.append(hour)
        var index = hourLength
        while index < characters.count {
            guard let part = Int(String(characters[index ..< index + 2])) else {
                return nil
            }
            numbers.append(part)
            index += 2
        }
    } else if parts.count >= 2 && parts.count <= 3 {
        for part in parts {
            guard part.count <= 2, let number = Int(part), number >= 0 else {
                return nil
            }
            numbers.append(number)
        }
    } else {
        return nil
    }
    var hour = numbers[0]
    let minute = numbers.count > 1 ? numbers[1] : 0
    let second = numbers.count > 2 ? numbers[2] : 0
    guard minute < 60, second < 60 else {
        return nil
    }
    if let isPm {
        guard hour >= 1 && hour <= 12 else {
            return nil
        }
        hour = hour % 12 + (isPm ? 12 : 0)
    } else if uses12HourClock && hour >= 1 && hour <= 12 {
        hour = hour % 12 + (currentHour >= 12 ? 12 : 0)
    }
    guard hour < 24 else {
        return nil
    }
    return (hour, minute, second)
}

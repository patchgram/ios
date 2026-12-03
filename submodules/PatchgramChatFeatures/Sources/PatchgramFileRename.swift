import Foundation
import UIKit
import SwiftSignalKit
import Display
import ComponentFlow
import TelegramCore
import AccountContext
import TelegramPresentationData
import PresentationDataUtils
import AlertComponent
import AlertMultilineInputFieldComponent
import PatchgramDesignCore

/// Patchgram: "Rename File" in the message menu. The name recipients see is the document's `FileName`
/// attribute, so a rename is always a change of that attribute, and nobody is asked anything unless
/// they open the menu:
///
/// - while the file is still being sent (or failed), the message is sent again from the same local data
///   under the new name and the old one is cancelled (`renamePendingFile`);
/// - after sending, the server cannot change a sent document's attributes, so the message is edited
///   with a copy of the same data uploaded as a new document under the new name
///   (`renamedFileForUpload`). That needs the file's data on this device, which own uploads and
///   downloaded files have.
public enum PatchgramFileRename {
    public static let maximumNameLength = 255

    /// The typed name, cleaned up; nil when nothing usable is left. Path separators and line breaks
    /// would not survive as part of a file name on the receiving side.
    public static func normalizedName(_ value: String) -> String? {
        var name = value.components(separatedBy: .newlines).joined(separator: " ")
        name = name.replacingOccurrences(of: "/", with: "_")
        name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty || name == "." || name == ".." {
            return nil
        }
        return name
    }

    /// A prompt holding `fileName`, with the part before the extension selected, so typing replaces
    /// the name and keeps the extension. The action button stays disabled while the name is empty.
    public static func namePrompt(context: AccountContext, title: String, actionTitle: String, fileName: String, apply: @escaping (String) -> Void, cancel: @escaping () -> Void = {}) -> ViewController {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let inputState = AlertMultilineInputFieldComponent.ExternalState()

        let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [
            AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: title))),
            AnyComponentWithIdentity(id: "input", component: AnyComponent(AlertMultilineInputFieldComponent(
                context: context,
                initialValue: NSAttributedString(string: fileName),
                placeholder: patchgramLocalized("File Name"),
                characterLimit: PatchgramFileRename.maximumNameLength,
                keyboardType: .default,
                autocapitalizationType: .none,
                autocorrectionType: .no,
                formatMenuAvailability: .none,
                emptyLineHandling: .notAllowed,
                isInitiallyFocused: true,
                externalState: inputState
            )))
        ]

        var didFinish = false
        let alert = AlertScreen(
            configuration: AlertScreen.Configuration(allowInputInset: true),
            content: content,
            actions: [
                .init(title: presentationData.strings.Common_Cancel, action: {
                    didFinish = true
                    cancel()
                }),
                .init(title: actionTitle, type: .default, action: {
                    didFinish = true
                    if let name = PatchgramFileRename.normalizedName(inputState.value.string) {
                        apply(name)
                    } else {
                        cancel()
                    }
                }, isEnabled: inputState.valueSignal |> map { value in
                    return PatchgramFileRename.normalizedName(value.string) != nil
                })
            ],
            updatedPresentationData: (presentationData, context.sharedContext.presentationData)
        )
        alert.dismissed = { _ in
            if !didFinish {
                didFinish = true
                cancel()
            }
        }

        // The field only accepts a selection once it has laid itself out.
        let stemLength = ((fileName as NSString).deletingPathExtension as NSString).length
        if stemLength > 0 && stemLength < (fileName as NSString).length {
            Queue.mainQueue().after(0.1, {
                if inputState.value.string == fileName {
                    inputState.setValue(NSAttributedString(string: fileName), selectionRange: 0 ..< stemLength)
                }
            })
        }
        return alert
    }

    public static func withFileName(_ attributes: [TelegramMediaFileAttribute], name: String) -> [TelegramMediaFileAttribute] {
        var result: [TelegramMediaFileAttribute] = []
        var replaced = false
        for attribute in attributes {
            if case .FileName = attribute {
                if !replaced {
                    result.append(.FileName(fileName: name))
                    replaced = true
                }
            } else {
                result.append(attribute)
            }
        }
        if !replaced {
            result.insert(.FileName(fileName: name), at: 0)
        }
        return result
    }

    /// An own message whose file is still on its way out: not yet on the server, or failed.
    public static func isSending(_ message: EngineRawMessage) -> Bool {
        return message.id.namespace == Namespaces.Message.Local && !message.flags.contains(.Incoming) && message.groupingKey == nil
    }

    /// The document a "Rename File" item applies to: the only media of the message, shown as a file
    /// (not a sticker, voice or round message, GIF or video). A sent message must also be editable,
    /// which the menu checks.
    public static func renamableFile(message: EngineRawMessage) -> TelegramMediaFile? {
        guard message.id.namespace == Namespaces.Message.Cloud || message.id.namespace == Namespaces.Message.ScheduledCloud || PatchgramFileRename.isSending(message) else {
            return nil
        }
        guard message.id.peerId.namespace != Namespaces.Peer.SecretChat else {
            return nil
        }
        if message.attributes.contains(where: { $0 is RichTextMessageAttribute }) {
            return nil
        }
        var file: TelegramMediaFile?
        for media in message.media {
            if let value = media as? TelegramMediaFile {
                if file != nil {
                    return nil
                }
                file = value
            } else if media is TelegramMediaWebpage {
                continue
            } else {
                return nil
            }
        }
        guard let file, file.fileName != nil else {
            return nil
        }
        if file.isSticker || file.isCustomEmoji || file.isVoice || file.isInstantVideo || file.isAnimated || file.isVideo {
            return nil
        }
        return file
    }

    /// The same data as a new local document named `name`, ready to be uploaded by an edit; nil when
    /// the data is not on this device. The thumbnail is carried over only when it is here too: the
    /// uploader cannot fetch a cloud thumbnail through a standalone reference.
    public static func renamedFileForUpload(context: AccountContext, file: TelegramMediaFile, name: String) -> TelegramMediaFile? {
        let resources = context.engine.resources
        let sourceId = EngineMediaResource.Id(file.resource.id)
        guard resources.completedResourcePath(id: sourceId) != nil else {
            return nil
        }
        let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: file.size)
        resources.copyResourceData(from: sourceId, to: EngineMediaResource.Id(resource.id), synchronous: true)
        guard resources.completedResourcePath(id: EngineMediaResource.Id(resource.id)) != nil else {
            return nil
        }

        var previewRepresentations: [TelegramMediaImageRepresentation] = []
        if let thumbnail = smallestImageRepresentation(file.previewRepresentations), resources.completedResourcePath(id: EngineMediaResource.Id(thumbnail.resource.id)) != nil {
            let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
            resources.copyResourceData(from: EngineMediaResource.Id(thumbnail.resource.id), to: EngineMediaResource.Id(thumbnailResource.id), synchronous: true)
            if resources.completedResourcePath(id: EngineMediaResource.Id(thumbnailResource.id)) != nil {
                previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: thumbnail.dimensions, resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            }
        }

        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
            partialReference: nil,
            resource: resource,
            previewRepresentations: previewRepresentations,
            videoThumbnails: [],
            immediateThumbnailData: file.immediateThumbnailData,
            mimeType: file.mimeType,
            size: file.size,
            attributes: PatchgramFileRename.withFileName(file.attributes, name: name),
            alternativeRepresentations: []
        )
    }

    public static func renameFile(context: AccountContext, message: EngineRawMessage, present: @escaping (ViewController) -> Void) {
        if PatchgramFileRename.isSending(message) {
            PatchgramFileRename.renamePendingFile(context: context, message: message, present: present)
        } else {
            PatchgramFileRename.renameSentFile(context: context, message: message, present: present)
        }
    }

    /// Renames the document of a message that is still being sent: the same message goes out again with
    /// the renamed document, which keeps the local data, and the old one is cancelled. Text, entities,
    /// reply, topic and the send options the message carries are kept.
    public static func renamePendingFile(context: AccountContext, message: EngineRawMessage, present: @escaping (ViewController) -> Void) {
        guard let file = PatchgramFileRename.renamableFile(message: message), let currentName = file.fileName else {
            return
        }
        let messageId = message.id
        let peerId = message.id.peerId
        let text = message.text
        let threadId = message.threadId
        var attributes: [EngineMessage.Attribute] = []
        var replySubject: EngineMessageReplySubject?
        for attribute in message.attributes {
            if let reply = attribute as? ReplyMessageAttribute {
                replySubject = EngineMessageReplySubject(messageId: reply.messageId, quote: reply.quote, innerSubject: reply.innerSubject)
            } else if attribute is TextEntitiesMessageAttribute || attribute is NotificationInfoMessageAttribute || attribute is SendAsMessageAttribute || attribute is InvertMediaMessageAttribute || attribute is MediaSpoilerMessageAttribute {
                attributes.append(attribute)
            }
        }
        var inlineStickers: [EngineMedia.Id: EngineRawMedia] = [:]
        for attribute in attributes {
            if let entities = attribute as? TextEntitiesMessageAttribute {
                for entity in entities.entities {
                    if case let .CustomEmoji(_, fileId) = entity.type {
                        let mediaId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
                        if let emojiFile = message.associatedMedia[mediaId] {
                            inlineStickers[mediaId] = emojiFile
                        }
                    }
                }
            }
        }

        present(PatchgramFileRename.namePrompt(context: context, title: patchgramLocalized("Rename File"), actionTitle: patchgramLocalized("Rename"), fileName: currentName, apply: { name in
            guard name != currentName else {
                return
            }
            // The message may have reached the server while the prompt was open; sending it again then
            // would post a second copy.
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
            |> deliverOnMainQueue).startStandalone(next: { current in
                guard current != nil else {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    present(textAlertController(context: context, title: nil, text: patchgramLocalized("The file has already been sent. Rename it from the message menu."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
                    return
                }
                let renamedFile = TelegramMediaFile(
                    fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
                    partialReference: nil,
                    resource: file.resource,
                    previewRepresentations: file.previewRepresentations,
                    videoThumbnails: file.videoThumbnails,
                    immediateThumbnailData: file.immediateThumbnailData,
                    mimeType: file.mimeType,
                    size: file.size,
                    attributes: PatchgramFileRename.withFileName(file.attributes, name: name),
                    alternativeRepresentations: []
                )
                let enqueueMessage: EnqueueMessage = .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: .standalone(media: renamedFile), threadId: threadId, replyToMessageId: replySubject, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                let _ = (enqueueMessages(account: context.account, peerId: peerId, messages: [enqueueMessage])
                |> deliverOnMainQueue).startStandalone(next: { _ in
                    let _ = context.engine.messages.deleteMessagesInteractively(messageIds: [messageId], type: .forEveryone).startStandalone()
                })
            })
        }))
    }

    /// Renames the document of a sent message by editing it: the caption, its entities and the media
    /// position are kept, only the document is replaced. The upload runs through the pending-edit
    /// manager, so the bubble shows its progress and the menu can cancel it.
    public static func renameSentFile(context: AccountContext, message: EngineRawMessage, present: @escaping (ViewController) -> Void) {
        guard let file = PatchgramFileRename.renamableFile(message: message), let currentName = file.fileName else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        guard context.engine.resources.completedResourcePath(id: EngineMediaResource.Id(file.resource.id)) != nil else {
            present(textAlertController(context: context, title: nil, text: patchgramLocalized("Download the file first."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
            return
        }
        let messageId = message.id
        let text = message.text
        let entities = message.textEntitiesAttribute
        let webpagePreviewAttribute = message.webpagePreviewAttribute
        let invertMediaAttribute = message.attributes.first(where: { $0 is InvertMediaMessageAttribute }) as? InvertMediaMessageAttribute
        var inlineStickers: [EngineMedia.Id: EngineRawMedia] = [:]
        for entity in entities?.entities ?? [] {
            if case let .CustomEmoji(_, fileId) = entity.type {
                let mediaId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
                if let emojiFile = message.associatedMedia[mediaId] {
                    inlineStickers[mediaId] = emojiFile
                }
            }
        }

        present(PatchgramFileRename.namePrompt(context: context, title: patchgramLocalized("Rename File"), actionTitle: patchgramLocalized("Rename"), fileName: currentName, apply: { name in
            guard name != currentName else {
                return
            }
            Queue.concurrentDefaultQueue().async {
                let renamedFile = PatchgramFileRename.renamedFileForUpload(context: context, file: file, name: name)
                Queue.mainQueue().async {
                    guard let renamedFile else {
                        present(textAlertController(context: context, title: nil, text: patchgramLocalized("Download the file first."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
                        return
                    }
                    context.account.pendingUpdateMessageManager.add(messageId: messageId, text: text, media: .update(.standalone(media: renamedFile)), entities: entities, richText: nil, inlineStickers: inlineStickers, webpagePreviewAttribute: webpagePreviewAttribute, invertMediaAttribute: invertMediaAttribute, disableUrlPreview: false)
                }
            }
        }))
    }
}

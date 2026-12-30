// VERBATIM COPY of TelegramCore/Sources/State/Serialization.swift (apiPrefix,
// redactChildrenOfType, shownTextFields, recursiveDescription), renamed to loggerDescription.
// The golden tests pin the logger's output, including redaction, against generated
// TelegramApi values. If Serialization.swift changes, re-copy it here.
import Foundation
@testable import TelegramApi

private let apiPrefix: String = {
    let type = _typeName(Api.User.self)
    let userType = "User"
    if type.hasSuffix(userType) {
        return String(type[type.startIndex ..< type.index(type.endIndex, offsetBy: -userType.count)])
    } else {
        return "TelegramApi.Api."
    }
}()

private let apiPrefixLength = apiPrefix.count

private let redactChildrenOfType: [String: Set<String>] = [
    "Message.message": Set(["message"]),
    "MessageMedia.messageMediaWidget": Set(["payload", "publicData", "chatData"]),
    "InputMedia.inputMediaWidget": Set(["html"]),
    "Updates.updateShortMessage": Set(["message"]),
    "Updates.updateShortChatMessage": Set(["message"]),
    "BotInlineMessage.botInlineMessageText": Set(["message"]),
    "DraftMessage.draftMessage": Set(["message"]),
    "InputSingleMedia.inputSingleMedia": Set(["message"]),
    "InputContact.inputPhoneContact": Set(["phone"]),
    "User.user": Set(["phone"]),
    "Update.updateUserPhone": Set(["phone"]),
    "GeoPoint.geoPoint": Set(["lat", "long"]),
    "InputGeoPoint.inputGeoPoint": Set(["lat", "long"]),
    "Birthday.birthday": Set(["*"])
]

/// The only strings a redacted description shows, by field name: they name a kind of thing, never what a person wrote,
/// typed, opened or is called. Every other string prints as `[[redacted]]`, so a new method or constructor is redacted
/// until its field is listed here; the tables above add the values that are not strings.
private let shownTextFields: Set<String> = [
    "type", "platform", "mimeType", "format", "thumbSize", "videoCodec", "surface",
    "langCode", "langPack", "iso2", "currency", "ipAddress"
]

func loggerDescription(redact: Bool, field: String? = nil, of value: Any) -> String {
    if redact {
        if let text = value as? String {
            return field.map(shownTextFields.contains) == true ? text : "[[redacted]]"
        }
        if let buffer = value as? Buffer {
            // Login tokens, password proofs, file references: the size says enough.
            return "[[\(buffer.size) bytes]]"
        }
    }
    let mirror = Mirror(reflecting: value)
    var result = ""
    if let displayStyle = mirror.displayStyle {
        switch displayStyle {
            case .enum:
                result.append(_typeName(mirror.subjectType))
                if result.hasPrefix(apiPrefix) {
                    result.removeSubrange(result.startIndex ..< result.index(result.startIndex, offsetBy: apiPrefixLength))
                }
                
                if let value = value as? TypeConstructorDescription {
                    let (consName, fields) = value.descriptionFields()
                    result.append(".")
                    result.append(consName)
                    
                    let redactChildren: Set<String>?
                    if redact {
                        redactChildren = redactChildrenOfType[result]
                    } else {
                        redactChildren = nil
                    }
                    
                    if !fields.isEmpty {
                        result.append("(")
                        var first = true
                        for (fieldName, fieldValue) in fields {
                            if first {
                                first = false
                            } else {
                                result.append(", ")
                            }
                            var redactValue: Bool = false
                            if let redactChildren = redactChildren, redactChildren.contains("*") {
                                redactValue = true
                            }
                            
                            result.append(fieldName)
                            result.append(": ")
                            if let redactChildren = redactChildren, redactChildren.contains(fieldName) {
                                redactValue = true
                            }
                            
                            if redactValue {
                                result.append("[[redacted]]")
                            } else {
                                result.append(loggerDescription(redact: redact, field: fieldName, of: fieldValue))
                            }
                        }
                        result.append(")")
                    }
                } else {
                    inner: for child in mirror.children {
                        if let label = child.label {
                            result.append(".")
                            result.append(label)
                        }
                        let redactChildren: Set<String>?
                        if redact {
                            redactChildren = redactChildrenOfType[result]
                        } else {
                            redactChildren = nil
                        }
                        let valueMirror = Mirror(reflecting: child.value)
                        if let displayStyle = valueMirror.displayStyle {
                            switch displayStyle {
                            case .tuple:
                                var hadChildren = false
                                for child in valueMirror.children {
                                    if !hadChildren {
                                        hadChildren = true
                                        result.append("(")
                                    } else {
                                        result.append(", ")
                                    }
                                    var redactValue: Bool = false
                                    if let redactChildren = redactChildren, redactChildren.contains("*") {
                                        redactValue = true
                                    }
                                    if let label = child.label {
                                        result.append(label)
                                        result.append(": ")
                                        if let redactChildren = redactChildren, redactChildren.contains(label) {
                                            redactValue = true
                                        }
                                    }
                                    
                                    if redactValue {
                                        result.append("[[redacted]]")
                                    } else {
                                        result.append(loggerDescription(redact: redact, field: child.label, of: child.value))
                                    }
                                }
                                if hadChildren {
                                    result.append(")")
                                }
                            default:
                                break
                            }
                        } else {
                            result.append("(")
                            result.append(loggerDescription(redact: redact, of: child.value))
                            result.append(")")
                        }
                        break
                    }
                }
            case .collection:
                result.append("[")
                var isFirst = true
                for child in mirror.children {
                    if isFirst {
                        isFirst = false
                    } else {
                        result.append(", ")
                    }
                    result.append(loggerDescription(redact: redact, field: field, of: child.value))
                }
                result.append("]")
            case .class:
                if let value = value as? ConstructorParameterDescription {
                    if let v = value.value {
                        result.append(loggerDescription(redact: redact, field: field, of: v))
                    } else {
                        result.append("nil")
                    }
                } else if let value = value as? TypeConstructorDescription {
                    let (consName, fields) = value.descriptionFields()
                    result.append(".")
                    result.append(consName)
                    
                    let redactChildren: Set<String>?
                    if redact {
                        redactChildren = redactChildrenOfType[result]
                    } else {
                        redactChildren = nil
                    }
                    
                    if !fields.isEmpty {
                        result.append("(")
                        var first = true
                        for (fieldName, fieldValue) in fields {
                            if first {
                                first = false
                            } else {
                                result.append(", ")
                            }
                            var redactValue: Bool = false
                            if let redactChildren = redactChildren, redactChildren.contains("*") {
                                redactValue = true
                            }
                            
                            result.append(fieldName)
                            result.append(": ")
                            if let redactChildren = redactChildren, redactChildren.contains(fieldName) {
                                redactValue = true
                            }
                            
                            if redactValue {
                                result.append("[[redacted]]")
                            } else {
                                result.append(loggerDescription(redact: redact, field: fieldName, of: fieldValue))
                            }
                        }
                        result.append(")")
                    }
                } else {
                    result.append("\(value)")
                }
            default:
                result.append("\(value)")
        }
    } else {
        result.append("\(value)")
    }
    return result
}

// VERBATIM COPY of TelegramCore/Sources/State/Serialization.swift lines 29–64 (redactFunctionParameters,
// apiFunctionDescription), renamed to loggerFunctionDescription with the redaction flag as a parameter.
private let redactFunctionParameters: [String: Set<String>] = [
    "messages.sendMessage": Set(["message"]),
    "messages.sendMedia": Set(["message"]),
    "messages.saveDraft": Set(["message"]),
    "messages.getWebPagePreview": Set(["message"])
]

func loggerFunctionDescription(redact: Bool, of desc: FunctionDescription) -> String {
    var result = desc.name
    if !desc.parameters.isEmpty {
        result.append("(")
        var first = true
        for param in desc.parameters {
            if first {
                first = false
            } else {
                result.append(", ")
            }
            result.append(param.0)
            result.append(": ")
            
            var redactParam = false
            if let redactParams = redactFunctionParameters[desc.name] {
                redactParam = redactParams.contains(param.0)
            }
            
            if redactParam, redact {
                result.append("[[redacted]]")
            } else {
                result.append(loggerDescription(redact: redact, field: param.0, of: param.1))
            }
        }
        result.append(")")
    }
    return result
}

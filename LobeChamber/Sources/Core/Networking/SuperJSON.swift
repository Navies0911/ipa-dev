import Foundation

/// Lossless typed representation for SuperJSON v2 values (including non-JSON primitives).
enum SuperJSONValue: Sendable, Equatable {
    case null
    case undefined
    case bool(Bool)
    case int(Int)
    case double(Double)
    case bigInt(String)
    case string(String)
    case date(Date)
    case url(URL)
    case regExp(pattern: String, flags: String)
    case set([SuperJSONValue])
    case map([(key: SuperJSONValue, value: SuperJSONValue)])
    case array([SuperJSONValue])
    case object([String: SuperJSONValue])

    static func == (lhs: SuperJSONValue, rhs: SuperJSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null), (.undefined, .undefined):
            return true
        case (.bool(let a), .bool(let b)):
            return a == b
        case (.int(let a), .int(let b)):
            return a == b
        case (.double(let a), .double(let b)):
            if a.isNaN && b.isNaN { return true }
            return a == b && a.sign == b.sign
        case (.bigInt(let a), .bigInt(let b)):
            return a == b
        case (.string(let a), .string(let b)):
            return a == b
        case (.date(let a), .date(let b)):
            return abs(a.timeIntervalSince1970 - b.timeIntervalSince1970) < 0.001
        case (.url(let a), .url(let b)):
            return a == b
        case (.regExp(let p1, let f1), .regExp(let p2, let f2)):
            return p1 == p2 && f1 == f2
        case (.set(let a), .set(let b)):
            return a == b
        case (.map(let a), .map(let b)):
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { $0.0.key == $0.1.key && $0.0.value == $0.1.value }
        case (.array(let a), .array(let b)):
            return a == b
        case (.object(let a), .object(let b)):
            return a == b
        default:
            return false
        }
    }
}

enum SuperJSON {
    // MARK: - Batch Envelope Helpers

    /// Encodes a single-item tRPC batch=1 payload: `{"0":{"json":...,"meta"?:...}}`.
    static func encodeBatchInput(_ input: JSONValue?, meta: JSONValue? = nil) throws -> Data {
        var entry: [String: JSONValue] = ["json": input ?? .null]
        if let meta, meta != .null {
            entry["meta"] = meta
        }
        let envelope: JSONValue = .object(["0": .object(entry)])
        let encoder = JSONEncoder()
        return try encoder.encode(envelope)
    }

    /// Encodes a `SuperJSONValue` directly into a tRPC batch=1 payload.
    static func encodeBatchValue(_ value: SuperJSONValue) throws -> Data {
        let serialized = serialize(value)
        return try encodeBatchInput(serialized.json, meta: serialized.meta)
    }

    /// Unwraps a tRPC batch=1 HTTP response into a normalized `JSONValue`.
    /// Handles standard tRPC error envelopes, 401 unauthorized, and non-tRPC JSON errors.
    static func decodeBatchResponse(_ data: Data, statusCode: Int, procedure: String) throws -> JSONValue {
        if statusCode == 401 {
            let msg = extractErrorMessage(from: data) ?? "Unauthorized"
            throw APIError.unauthorized(msg)
        }

        let payload: JSONValue?
        if data.isEmpty {
            payload = nil
        } else {
            payload = try? JSONDecoder().decode(JSONValue.self, from: data)
        }

        if let payload {
            let item: JSONValue
            let isBatchArray: Bool
            if case .array(let arr) = payload, let first = arr.first {
                item = first
                isBatchArray = true
            } else {
                item = payload
                isBatchArray = false
            }

            if let errorVal = item["error"], errorVal != .null {
                let isTRPCEnvelope: Bool
                if case .object(let errDict) = errorVal {
                    isTRPCEnvelope = errDict["json"] != nil
                        || errDict["data"]?["code"] != nil
                        || errDict["data"]?["httpStatus"] != nil
                        || (errDict["code"] != nil && errDict["code"] != .null)
                        || (isBatchArray && errDict["message"] != nil)
                } else {
                    isTRPCEnvelope = false
                }

                if isTRPCEnvelope {
                    let errJson = errorVal["json"] ?? errorVal
                    let code = errJson["data"]?["code"]?.stringValue ?? errJson["code"]?.stringValue
                    let httpStatus = errJson["data"]?["httpStatus"]?.intValue
                    let message = errJson["message"]?.stringValue
                        ?? errorVal["message"]?.stringValue
                        ?? "tRPC request failed"
                    if code == "UNAUTHORIZED" || httpStatus == 401 {
                        throw APIError.unauthorized(message)
                    }
                    if code == "PRECONDITION_FAILED" || httpStatus == 412 {
                        throw APIError.preconditionFailed(message)
                    }
                    throw APIError.trpcError(code: code, message: message)
                }

                let message = extractFallbackMessage(from: item) ?? "Request failed on \(procedure)"
                if !(200..<300).contains(statusCode) {
                    throw APIError.httpError(statusCode: statusCode, message: message)
                }
                throw APIError.trpcError(code: nil, message: message)
            }

            if !(200..<300).contains(statusCode) {
                let detail = extractFallbackMessage(from: item) ?? "Request failed on \(procedure)"
                throw APIError.httpError(statusCode: statusCode, message: detail)
            }

            guard let resultData = item["result"]?["data"], resultData != .null else {
                return .null
            }
            let json = resultData["json"] ?? .null
            let meta = resultData["meta"]
            return deserialize(json: json, meta: meta)
        }

        if !(200..<300).contains(statusCode) {
            let rawText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let snippet = rawText.isEmpty ? "Request failed on \(procedure)" : String(rawText.prefix(240))
            throw APIError.httpError(statusCode: statusCode, message: snippet)
        }

        return .null
    }

    // MARK: - Typed SuperJSON Serialize / Deserialize

    static func serialize(_ value: SuperJSONValue) -> (json: JSONValue, meta: JSONValue?) {
        var valueMeta: [String: JSONValue] = [:]
        var rootAnnotation: JSONValue?
        let json = encodeNode(value, path: [], rootAnnotation: &rootAnnotation, valueMeta: &valueMeta)

        var metaDict: [String: JSONValue] = [:]
        if let rootAnnotation {
            metaDict["values"] = rootAnnotation
        } else if !valueMeta.isEmpty {
            metaDict["values"] = .object(valueMeta)
        }
        return (json, metaDict.isEmpty ? nil : .object(metaDict))
    }

    /// Normalizes a SuperJSON `(json, meta)` pair into a strict `JSONValue` safe for `JSONDecoder`.
    /// - Resolves `referentialEqualities`
    /// - Keeps `Date` as ISO-8601 string (converting numeric timestamps when annotated)
    /// - Converts `undefined` to `.null` (and removes `undefined` object keys)
    /// - Converts non-finite numbers (`NaN`, `Infinity`, `-Infinity`) to `.null` (and `"-0"` to `0`)
    /// - Converts string-keyed `map` to `.object` (preserving `[k, v]` array for non-string keys)
    static func deserialize(json: JSONValue, meta: JSONValue?) -> JSONValue {
        guard let meta, case .object(let metaDict) = meta else {
            return json
        }
        var result = json
        if let refEq = metaDict["referentialEqualities"] {
            result = applyReferentialEqualities(result, equalities: refEq)
        }
        if let values = metaDict["values"] {
            result = applyValuesMetaToJSON(result, values: values)
        }
        return result
    }

    /// Deserializes a SuperJSON `(json, meta)` pair into a lossless `SuperJSONValue`.
    static func deserializeToValue(json: JSONValue, meta: JSONValue?) -> SuperJSONValue {
        var prepared = json
        if let refEq = meta?["referentialEqualities"] {
            prepared = applyReferentialEqualities(prepared, equalities: refEq)
        }
        var typed = jsonToSuperJSON(prepared)
        if let values = meta?["values"] {
            typed = applyValuesMetaToTyped(typed, values: values)
        }
        return typed
    }

    // MARK: - Internal Encoding

    private static func encodeNode(
        _ value: SuperJSONValue,
        path: [String],
        rootAnnotation: inout JSONValue?,
        valueMeta: inout [String: JSONValue]
    ) -> JSONValue {
        func record(_ annotation: JSONValue) {
            if path.isEmpty {
                rootAnnotation = annotation
            } else {
                valueMeta[joinPath(path)] = annotation
            }
        }

        switch value {
        case .null:
            return .null
        case .undefined:
            record(.array([.string("undefined")]))
            return .null
        case .bool(let b):
            return .bool(b)
        case .int(let i):
            return .int(i)
        case .double(let d):
            if d.isNaN {
                record(.array([.string("number")]))
                return .string("NaN")
            }
            if d.isInfinite {
                record(.array([.string("number")]))
                return .string(d.sign == .minus ? "-Infinity" : "Infinity")
            }
            if d == 0 && d.sign == .minus {
                record(.array([.string("number")]))
                return .string("-0")
            }
            return .double(d)
        case .bigInt(let s):
            record(.array([.string("bigint")]))
            return .string(s)
        case .string(let s):
            return .string(s)
        case .date(let date):
            record(.array([.string("Date")]))
            return .string(DateParser.iso8601String(from: date))
        case .url(let url):
            record(.array([.string("URL")]))
            return .string(url.absoluteString)
        case .regExp(let pattern, let flags):
            record(.array([.string("regexp")]))
            return .string("/\(pattern)/\(flags)")
        case .set(let items):
            var innerMeta: [String: JSONValue] = [:]
            var dummyRoot: JSONValue?
            let encoded = items.enumerated().map { idx, item in
                encodeNode(item, path: [String(idx)], rootAnnotation: &dummyRoot, valueMeta: &innerMeta)
            }
            if innerMeta.isEmpty {
                record(.array([.string("set")]))
            } else {
                record(.array([.string("set"), .object(innerMeta)]))
            }
            return .array(encoded)
        case .map(let entries):
            var innerMeta: [String: JSONValue] = [:]
            var dummyRoot: JSONValue?
            let encoded = entries.enumerated().map { idx, pair -> JSONValue in
                let k = encodeNode(pair.key, path: [String(idx), "0"], rootAnnotation: &dummyRoot, valueMeta: &innerMeta)
                let v = encodeNode(pair.value, path: [String(idx), "1"], rootAnnotation: &dummyRoot, valueMeta: &innerMeta)
                return .array([k, v])
            }
            if innerMeta.isEmpty {
                record(.array([.string("map")]))
            } else {
                record(.array([.string("map"), .object(innerMeta)]))
            }
            return .array(encoded)
        case .array(let items):
            return .array(items.enumerated().map { idx, item in
                encodeNode(item, path: path + [String(idx)], rootAnnotation: &rootAnnotation, valueMeta: &valueMeta)
            })
        case .object(let dict):
            var out: [String: JSONValue] = [:]
            for key in dict.keys.sorted() {
                if let child = dict[key] {
                    out[key] = encodeNode(child, path: path + [key], rootAnnotation: &rootAnnotation, valueMeta: &valueMeta)
                }
            }
            return .object(out)
        }
    }

    // MARK: - Internal Path & Meta Application (JSONValue)

    private static func applyReferentialEqualities(_ root: JSONValue, equalities: JSONValue) -> JSONValue {
        guard case .object(let dict) = equalities else { return root }
        var current = root
        for (sourceKey, targetsVal) in dict {
            guard case .array(let targets) = targetsVal else { continue }
            let sourcePath = sourceKey.isEmpty ? [] : splitPath(sourceKey)
            guard let sourceValue = getJSON(in: current, at: sourcePath) else { continue }
            for targetVal in targets {
                guard let targetKey = targetVal.stringValue else { continue }
                let targetPath = splitPath(targetKey)
                current = setJSON(in: current, at: targetPath, to: sourceValue)
            }
        }
        return current
    }

    private static func applyValuesMetaToJSON(_ root: JSONValue, values: JSONValue) -> JSONValue {
        switch values {
        case .array(let annotation):
            return transformJSONNode(root, annotation: annotation)
        case .object(let map):
            var current = root
            // Apply deeper paths first so parent container annotations transform already-normalized children
            let sortedKeys = map.keys.sorted { splitPath($0).count > splitPath($1).count }
            for key in sortedKeys {
                guard let ann = map[key]?.arrayValue else { continue }
                let path = splitPath(key)
                let isUndefined = ann.first?.stringValue == "undefined"
                if isUndefined && !path.isEmpty {
                    current = removeOrNullUndefinedJSON(in: current, at: path)
                } else if let existing = getJSON(in: current, at: path) {
                    let transformed = transformJSONNode(existing, annotation: ann)
                    current = setJSON(in: current, at: path, to: transformed)
                }
            }
            return current
        default:
            return root
        }
    }

    private static func transformJSONNode(_ value: JSONValue, annotation: [JSONValue]) -> JSONValue {
        guard let kind = annotation.first?.stringValue else { return value }
        var node = value
        if annotation.count > 1 {
            let nested = annotation[1]
            node = applyValuesMetaToJSON(node, values: nested)
        }
        switch kind {
        case "Date":
            if case .string(let s) = node { return .string(s) }
            if let num = node.doubleValue, num.isFinite {
                let date = abs(num) > 100_000_000_000
                    ? Date(timeIntervalSince1970: num / 1000.0)
                    : Date(timeIntervalSince1970: num)
                return .string(DateParser.iso8601String(from: date))
            }
            return node
        case "undefined":
            return .null
        case "bigint":
            if case .string = node { return node }
            if let s = node.stringValue { return .string(s) }
            return node
        case "number":
            if case .string(let s) = node {
                switch s {
                case "NaN", "Infinity", "-Infinity":
                    return .null
                case "-0":
                    return .double(0)
                default:
                    if let d = Double(s), d.isFinite { return .double(d) }
                    return .null
                }
            }
            return node
        case "map":
            if case .array(let pairs) = node {
                var obj: [String: JSONValue] = [:]
                var allStrings = true
                for pair in pairs {
                    guard case .array(let kv) = pair, kv.count == 2,
                          case .string(let k) = kv[0] else {
                        allStrings = false
                        break
                    }
                    obj[k] = kv[1]
                }
                if allStrings {
                    return .object(obj)
                }
            }
            return node
        case "set", "regexp", "URL":
            return node
        default:
            return node
        }
    }

    private static func getJSON(in root: JSONValue, at path: [String]) -> JSONValue? {
        guard let head = path.first else { return root }
        let tail = Array(path.dropFirst())
        switch root {
        case .object(let dict):
            guard let child = dict[head] else { return nil }
            return getJSON(in: child, at: tail)
        case .array(let arr):
            guard let idx = Int(head), arr.indices.contains(idx) else { return nil }
            return getJSON(in: arr[idx], at: tail)
        default:
            return nil
        }
    }

    private static func setJSON(in root: JSONValue, at path: [String], to newValue: JSONValue) -> JSONValue {
        guard let head = path.first else { return newValue }
        let tail = Array(path.dropFirst())
        switch root {
        case .object(var dict):
            let child = dict[head] ?? .null
            dict[head] = setJSON(in: child, at: tail, to: newValue)
            return .object(dict)
        case .array(var arr):
            guard let idx = Int(head), arr.indices.contains(idx) else { return root }
            arr[idx] = setJSON(in: arr[idx], at: tail, to: newValue)
            return .array(arr)
        default:
            return root
        }
    }

    private static func removeOrNullUndefinedJSON(in root: JSONValue, at path: [String]) -> JSONValue {
        guard let head = path.first else { return .null }
        let tail = Array(path.dropFirst())
        switch root {
        case .object(var dict):
            if tail.isEmpty {
                dict.removeValue(forKey: head)
            } else if let child = dict[head] {
                dict[head] = removeOrNullUndefinedJSON(in: child, at: tail)
            }
            return .object(dict)
        case .array(var arr):
            guard let idx = Int(head), arr.indices.contains(idx) else { return root }
            if tail.isEmpty {
                arr[idx] = .null
            } else {
                arr[idx] = removeOrNullUndefinedJSON(in: arr[idx], at: tail)
            }
            return .array(arr)
        default:
            return root
        }
    }

    // MARK: - Internal Meta Application (SuperJSONValue)

    private static func jsonToSuperJSON(_ value: JSONValue) -> SuperJSONValue {
        switch value {
        case .null: return .null
        case .bool(let b): return .bool(b)
        case .int(let i): return .int(i)
        case .double(let d): return .double(d)
        case .string(let s): return .string(s)
        case .array(let arr): return .array(arr.map(jsonToSuperJSON))
        case .object(let dict): return .object(dict.mapValues(jsonToSuperJSON))
        }
    }

    private static func applyValuesMetaToTyped(_ root: SuperJSONValue, values: JSONValue) -> SuperJSONValue {
        switch values {
        case .array(let annotation):
            return transformTypedNode(root, annotation: annotation)
        case .object(let map):
            var current = root
            let sortedKeys = map.keys.sorted { splitPath($0).count > splitPath($1).count }
            for key in sortedKeys {
                guard let ann = map[key]?.arrayValue else { continue }
                let path = splitPath(key)
                if let existing = getTyped(in: current, at: path) {
                    current = setTyped(in: current, at: path, to: transformTypedNode(existing, annotation: ann))
                } else if ann.first?.stringValue == "undefined" {
                    current = setTyped(in: current, at: path, to: .undefined)
                }
            }
            return current
        default:
            return root
        }
    }

    private static func transformTypedNode(_ value: SuperJSONValue, annotation: [JSONValue]) -> SuperJSONValue {
        guard let kind = annotation.first?.stringValue else { return value }
        var node = value
        if annotation.count > 1 {
            node = applyValuesMetaToTyped(node, values: annotation[1])
        }
        switch kind {
        case "Date":
            if case .string(let s) = node, let date = DateParser.parse(s) {
                return .date(date)
            }
            if case .double(let d) = node, d.isFinite {
                return .date(Date(timeIntervalSince1970: abs(d) > 100_000_000_000 ? d / 1000.0 : d))
            }
            if case .int(let i) = node {
                let d = Double(i)
                return .date(Date(timeIntervalSince1970: abs(d) > 100_000_000_000 ? d / 1000.0 : d))
            }
            return node
        case "undefined":
            return .undefined
        case "bigint":
            if case .string(let s) = node { return .bigInt(s) }
            if case .int(let i) = node { return .bigInt(String(i)) }
            return node
        case "number":
            if case .string(let s) = node {
                switch s {
                case "NaN": return .double(.nan)
                case "Infinity": return .double(.infinity)
                case "-Infinity": return .double(-.infinity)
                case "-0": return .double(-0.0)
                default:
                    if let d = Double(s) { return .double(d) }
                }
            }
            return node
        case "URL":
            if case .string(let s) = node, let url = URL(string: s) {
                return .url(url)
            }
            return node
        case "regexp":
            if case .string(let s) = node, s.hasPrefix("/"),
               let lastSlash = s.lastIndex(of: "/"), lastSlash != s.startIndex {
                let pattern = String(s[s.index(after: s.startIndex)..<lastSlash])
                let flags = String(s[s.index(after: lastSlash)...])
                return .regExp(pattern: pattern, flags: flags)
            }
            return node
        case "set":
            if case .array(let items) = node {
                return .set(items)
            }
            return node
        case "map":
            if case .array(let pairs) = node {
                let mapped: [(key: SuperJSONValue, value: SuperJSONValue)] = pairs.compactMap { pair in
                    guard case .array(let kv) = pair, kv.count == 2 else { return nil }
                    return (kv[0], kv[1])
                }
                return .map(mapped)
            }
            return node
        default:
            return node
        }
    }

    private static func getTyped(in root: SuperJSONValue, at path: [String]) -> SuperJSONValue? {
        guard let head = path.first else { return root }
        let tail = Array(path.dropFirst())
        switch root {
        case .object(let dict):
            guard let child = dict[head] else { return nil }
            return getTyped(in: child, at: tail)
        case .array(let arr):
            guard let idx = Int(head), arr.indices.contains(idx) else { return nil }
            return getTyped(in: arr[idx], at: tail)
        default:
            return nil
        }
    }

    private static func setTyped(in root: SuperJSONValue, at path: [String], to newValue: SuperJSONValue) -> SuperJSONValue {
        guard let head = path.first else { return newValue }
        let tail = Array(path.dropFirst())
        switch root {
        case .object(var dict):
            let child = dict[head] ?? .null
            dict[head] = setTyped(in: child, at: tail, to: newValue)
            return .object(dict)
        case .array(var arr):
            guard let idx = Int(head), arr.indices.contains(idx) else { return root }
            arr[idx] = setTyped(in: arr[idx], at: tail, to: newValue)
            return .array(arr)
        default:
            return root
        }
    }

    // MARK: - Path Escaping & Error Extraction

    static func splitPath(_ raw: String) -> [String] {
        guard !raw.isEmpty else { return [] }
        var segments: [String] = []
        var current = ""
        var escaped = false
        for ch in raw {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "." {
                segments.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        segments.append(current)
        return segments
    }

    static func joinPath(_ segments: [String]) -> String {
        segments.map { segment in
            segment
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ".", with: "\\.")
        }.joined(separator: ".")
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return nil
        }
        let item = json.arrayValue?.first ?? json
        return extractFallbackMessage(from: item)
    }

    private static func extractFallbackMessage(from value: JSONValue) -> String? {
        if let msg = value["message"]?.stringValue, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return msg.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let err = value["error"]?.stringValue, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return err.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let nestedMsg = value["error"]?["message"]?.stringValue, !nestedMsg.isEmpty {
            return nestedMsg
        }
        if let nestedJsonMsg = value["error"]?["json"]?["message"]?.stringValue, !nestedJsonMsg.isEmpty {
            return nestedJsonMsg
        }
        if let detail = value["detail"]?.stringValue, !detail.isEmpty {
            return detail
        }
        if let statusText = value["statusText"]?.stringValue, !statusText.isEmpty {
            return statusText
        }
        return nil
    }
}

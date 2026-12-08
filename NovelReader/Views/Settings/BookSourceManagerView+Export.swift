import SwiftUI
import UniformTypeIdentifiers

struct BookSourceJSONDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data

    init(data: Data = Data("[]".utf8)) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension BookSourceManagerView {
    func prepareJSONExport(_ records: [BookSourceRecord]) {
        do {
            let entries = records.map { BookSourceJSONExport.Entry(rawJSON: $0.rawJSON, enabled: $0.enabled, group: $0.groupName) }
            exportDocument = BookSourceJSONDocument(data: try BookSourceJSONExport.encode(entries))
            showJSONExport = true
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }
}

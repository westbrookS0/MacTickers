import Foundation

/// Display labels and opaque script and project tokens can enter local history.
/// Neither raw launch arguments, full paths nor the environment are stored.
struct PythonTask: Codable, Equatable, Hashable {
    let script: String
    let project: String
    let kind: String

    // nil means a legacy row. An empty token explicitly disallows grouping.
    var groupID: String? = nil
    var projectID: String? = nil

    var json: [String:Any] {
        var row = ["script":script, "project":project, "kind":kind]
        row["groupID"] = groupID
        row["projectID"] = projectID
        return row
    }
}

import Foundation

let configuration = URLSessionConfiguration.ephemeral
configuration.timeoutIntervalForRequest = 15
configuration.timeoutIntervalForResource = 20
let endpoint = URL(string: CommandLine.arguments[1])!
let session = URLSession(configuration: configuration)
session.dataTask(with: endpoint) { data, response, error in
    guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
          let data, let body = String(data: data, encoding: .utf8),
          let range = body.range(of: #"\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b"#,
                                 options: .regularExpression) else {
        FileHandle.standardError.write(Data("Probe request failed: \(String(describing: error))\n".utf8))
        exit(2)
    }
    FileHandle.standardOutput.write(Data((String(body[range]) + "\n").utf8))
    exit(0)
}.resume()
dispatchMain()

import Foundation
import AVFoundation

// Build separately. Only called with explicit public sample links during development.
@main struct Probe {
    static func main() async {
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/probe")
        let args = CommandLine.arguments.dropFirst()
        let dry = args.contains("--resolve")
        var failed = false
        for text in args.filter({ !$0.hasPrefix("--") }) {
            guard let link = ShareLink.extract(text).first else { print("No link"); failed = true; continue }
            print(link.site.rawValue, link.label)
            do {
                if dry {
                    let n = Network()
                    let expanded = try await n.expand(link)
                    print("Resolved", expanded.label)
                    let movie = try await n.resolve(expanded).0
                    print(movie.title, movie.video.count, movie.audio.count)
                    continue
                }
                let file = try await Transfer.save(link, to: dir) { event in
                    switch event {
                    case let .progress(msg, value): print(msg, value ?? -1)
                    case let .name(title): print(title)
                    case let .resolved(full): print("Resolved", full.label)
                    }
                }
                let asset = AVURLAsset(url: file)
                let duration = try await asset.load(.duration)
                let tracks = try await asset.load(.tracks)
                print("Saved", file.lastPathComponent, duration.seconds, tracks.map { $0.mediaType.rawValue })
            } catch {
                failed = true
                print("Error", friendlyError(error), (error as NSError).domain, (error as NSError).code)
            }
        }
        if failed { exit(1) }
    }
}

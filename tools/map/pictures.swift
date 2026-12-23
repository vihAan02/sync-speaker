// Pictures of the codes: this Mac's own, a MacBook Air's and that of a TV on a Mac.
import AppKit
import SwiftUI
@MainActor func save(_ letter: String, _ size: CGSize, _ scale: Double, _ mm: CGSize?, _ file: String) { let r = ImageRenderer(content: MapTarget(speaker: SpeakerID(rawValue: letter), screen: size, pixelsPerPoint: scale, millimeters: mm)!.frame(width: size.width, height: size.height)); r.scale = scale; try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file)) }
MainActor.assumeIsolated { save("A", CGSize(width: 1512, height: 982), 2, CGSize(width: 301.2, height: 195.6), "this-mac.png"); save("B", CGSize(width: 1470, height: 956), 2, CGSize(width: 292, height: 190), "air-b.png"); save("C", CGSize(width: 1920, height: 1080), 1, nil, "tv-mac.png") }

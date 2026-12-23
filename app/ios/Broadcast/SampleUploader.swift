//
//  SampleUploader.swift
//  Broadcast Extension
//
//  Created by Alex-Dan Bumbu on 22/03/2021.
//  Copyright © 2021 8x8, Inc. All rights reserved.
//

import Foundation
import QuartzCore
import ReplayKit
import OSLog

private enum Constants {
    static let jpegQuality: Float = 0.7
}

class SampleUploader {
    
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
    
    // ReplayKit's samples, the app's word on who is watching and the end of
    // each packet come from different threads. Decide and prepare on this one.
    private let queue = DispatchQueue(label: "com.destinovacall.app.broadcast.upload")
    // Hold one encoded frame if ReplayKit starts before WebRTC opens its
    // socket. A static screen may not produce another sample on connection.
    private var isReady = true
    private let connection: SocketConnection
  
    // The socket's, on the main thread.
    private var dataToSend: ScreenPacket?
    private var byteIndex = 0
    private var cadence = ScreenShareCadence()
    private var thermals = ScreenShareThermals()
    private var viewers = ScreenShareViewers()
    // Only while nobody watches and for two seconds after (see ScreenShareViewers).
    private var newest: CMSampleBuffer?
    private var newestWaits = false

    init(connection: SocketConnection) {
        self.connection = connection
      
        setupConnection()
    }
  
    @discardableResult func send(sample buffer: CMSampleBuffer) -> Bool {
        queue.sync {
            newest = viewers.keepsNewest(at: CACurrentMediaTime()) ? buffer : nil
            return upload(buffer)
        }
    }

    /// Whether anybody watches this screen (SampleHandler.listenForViewers).
    func watched(_ on: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            let now = CACurrentMediaTime()
            guard on else { return self.viewers.nobody(at: now) }
            self.viewers.somebody(at: now)
            self.sendNewest()
        }
    }

    func close() {
        queue.async { [weak self] in
            self?.newest = nil
        }
    }
}

private extension SampleUploader {

    func upload(_ buffer: CMSampleBuffer) -> Bool {
        guard isReady else {
            return false
        }
        // Match the call's sender limit *before* preparing a JPEG, moving it
        // across the socket and decoding it in the app. Use a monotonic clock
        // so a ReplayKit timestamp reset can't suppress subsequent frames.
        let now = CACurrentMediaTime()
        let limit = thermals.limit(at: now) { ProcessInfo.processInfo.thermalState.rawValue }
        let fps = viewers.limit(limit, at: now)
        // Only commit the slot after successful preparation. The next
        // sample could be the last one shown on a static screen.
        var candidate = cadence
        guard candidate.accept(now, fps: fps) else { return false }
        isReady = false

        guard let message = autoreleasepool(invoking: { prepare(sample: buffer) }) else {
            isReady = true
            return false
        }
        cadence = candidate
        viewers.sent(at: now)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.dataToSend = message
            self.byteIndex = 0
            self.sendDataChunk()
        }
        
        return true
    }

    /// The picture a viewer who just came would otherwise wait for until something moves on the screen.
    func sendNewest() {
        guard let newest, viewers.wantsNewest(at: CACurrentMediaTime()) else { return }
        // A packet still on its way: right after it.
        newestWaits = !isReady
        if isReady { _ = upload(newest) }
    }

    func packetSent() {
        isReady = true
        guard newestWaits else { return }
        newestWaits = false
        sendNewest()
    }
    
    func setupConnection() {
        connection.didOpen = { [weak self] in
            self?.sendDataChunk()
        }
        connection.streamHasSpaceAvailable = { [weak self] in
            self?.sendDataChunk()
        }
    }
    
    func sendDataChunk() {
        // A writable socket during JPEG preparation must not admit another frame.
        guard let dataToSend else { return }
      
        // A writable event can cover several packet chunks. Resume from the
        // actual offset on the next event if the socket applies backpressure.
        while byteIndex < dataToSend.count {
            let length = dataToSend.write(from: byteIndex) { ptr, length in
                connection.writeToStream(buffer: ptr, maxLength: length)
            }
            if length < 0 {
                os_log(.error, log: broadcastLogger, "writeBufferToStream failure")
                return
            }
            guard length > 0 else { return }
            byteIndex += length
        }
        self.dataToSend = nil
        byteIndex = 0
        queue.async { [weak self] in
            self?.packetSent()
        }
    }
    
    func prepare(sample buffer: CMSampleBuffer) -> ScreenPacket? {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(buffer) else {
            os_log(.debug, log: broadcastLogger, "image buffer not available")
            return nil
        }
        
        // Core Image consumes the pixel buffer directly. CPU locking would force synchronization.
        let fullWidth = CVPixelBufferGetWidth(imageBuffer)
        let fullHeight = CVPixelBufferGetHeight(imageBuffer)
        let (width, height) = ScreenPacket.dimensions(fullWidth, fullHeight)
        let orientation = CMGetAttachment(buffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil)?.uintValue ?? 0

        let scaleTransform = CGAffineTransform(scaleX: CGFloat(width) / CGFloat(fullWidth), y: CGFloat(height) / CGFloat(fullHeight))
        let bufferData = self.jpegData(from: imageBuffer, scale: scaleTransform)
        
        guard let messageData = bufferData else {
            os_log(.debug, log: broadcastLogger, "corrupted image buffer")
            return nil
        }
              
        return ScreenPacket(jpeg: messageData, width: width, height: height, orientation: orientation)
    }
    
    func jpegData(from buffer: CVPixelBuffer, scale scaleTransform: CGAffineTransform) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: scaleTransform)
        
        guard let colorSpace = SampleUploader.colorSpace else {
            return nil
        }
      
        let options: [CIImageRepresentationOption: Float] = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: Constants.jpegQuality]

        return SampleUploader.imageContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
    }
}

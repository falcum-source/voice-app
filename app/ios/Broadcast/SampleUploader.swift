//
//  SampleUploader.swift
//  Broadcast Extension
//
//  Created by Alex-Dan Bumbu on 22/03/2021.
//  Copyright © 2021 8x8, Inc. All rights reserved.
//

import Foundation
import ReplayKit
import OSLog

private enum Constants {
    static let bufferMaxLength = 10240
    // The app sends the screen at 1080p and 30 fps at most, so nothing bigger or faster is passed on: an iPad's
    // screen is up to 2732x2048, and every frame at full size (as a top-quality JPEG) made iPads overheat.
    static let maxLongSide = 1920.0
    static let minFrameGap = 1.0 / 30.0 - 0.004
    static let jpegQuality: Float = 0.7
}

class SampleUploader {
    
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    
    @Atomic private var isReady = false
    private var connection: SocketConnection
  
    private var dataToSend: Data?
    private var byteIndex = 0
    private var lastSent = CMTime.invalid
  
    private let serialQueue: DispatchQueue
    
    init(connection: SocketConnection) {
        self.connection = connection
        self.serialQueue = DispatchQueue(label: "org.jitsi.meet.broadcast.sampleUploader")
      
        setupConnection()
    }
  
    @discardableResult func send(sample buffer: CMSampleBuffer) -> Bool {
        guard isReady else {
            return false
        }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer)
        if lastSent.isValid && time.isValid && CMTimeGetSeconds(CMTimeSubtract(time, lastSent)) < Constants.minFrameGap {
            return false
        }
        lastSent = time
        
        isReady = false

        guard let message = autoreleasepool(invoking: { prepare(sample: buffer) }) else {
            isReady = true
            return false
        }
        serialQueue.async { [weak self] in
            guard let self else { return }
            self.dataToSend = message
            self.byteIndex = 0
            self.sendDataChunk()
        }
        
        return true
    }
}

private extension SampleUploader {
    
    func setupConnection() {
        connection.didOpen = { [weak self] in
            self?.isReady = true
        }
        connection.streamHasSpaceAvailable = { [weak self] in
            self?.serialQueue.async { [weak self] in self?.sendDataChunk() }
        }
    }
    
    func sendDataChunk() {
        // A writable socket during JPEG preparation must not admit another frame.
        guard let dataToSend else { return }
      
        var bytesLeft = dataToSend.count - byteIndex
        var length = bytesLeft > Constants.bufferMaxLength ? Constants.bufferMaxLength : bytesLeft

        length = dataToSend.withUnsafeBytes {
            guard let ptr = $0.bindMemory(to: UInt8.self).baseAddress else {
                return 0
            }

            return connection.writeToStream(buffer: ptr.advanced(by: byteIndex), maxLength: length)
        }

        if length > 0 {
            byteIndex += length
            bytesLeft -= length

            if bytesLeft == 0 {
                self.dataToSend = nil
                byteIndex = 0
                isReady = true
            }
        } else {
            os_log(.debug, log: broadcastLogger, "writeBufferToStream failure")
        }
      
    }
    
    func prepare(sample buffer: CMSampleBuffer) -> Data? {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(buffer) else {
            os_log(.debug, log: broadcastLogger, "image buffer not available")
            return nil
        }
        
        // Core Image consumes the pixel buffer directly. CPU locking would force synchronization.
        let fullWidth = CVPixelBufferGetWidth(imageBuffer)
        let fullHeight = CVPixelBufferGetHeight(imageBuffer)
        let scale = min(1.0, Constants.maxLongSide / Double(max(fullWidth, fullHeight, 1)))
        // Even sizes, which the video encoder wants.
        let width = max(2, Int(Double(fullWidth) * scale) & ~1)
        let height = max(2, Int(Double(fullHeight) * scale) & ~1)
        let orientation = CMGetAttachment(buffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil)?.uintValue ?? 0

        let scaleTransform = CGAffineTransform(scaleX: CGFloat(width) / CGFloat(fullWidth), y: CGFloat(height) / CGFloat(fullHeight))
        let bufferData = self.jpegData(from: imageBuffer, scale: scaleTransform)
        
        guard let messageData = bufferData else {
            os_log(.debug, log: broadcastLogger, "corrupted image buffer")
            return nil
        }
              
        let httpResponse = CFHTTPMessageCreateResponse(nil, 200, nil, kCFHTTPVersion1_1).takeRetainedValue()
        CFHTTPMessageSetHeaderFieldValue(httpResponse, "Content-Length" as CFString, String(messageData.count) as CFString)
        CFHTTPMessageSetHeaderFieldValue(httpResponse, "Buffer-Width" as CFString, String(width) as CFString)
        CFHTTPMessageSetHeaderFieldValue(httpResponse, "Buffer-Height" as CFString, String(height) as CFString)
        CFHTTPMessageSetHeaderFieldValue(httpResponse, "Buffer-Orientation" as CFString, String(orientation) as CFString)
        
        CFHTTPMessageSetBody(httpResponse, messageData as CFData)
        
        let serializedMessage = CFHTTPMessageCopySerializedMessage(httpResponse)?.takeRetainedValue() as Data?
      
        return serializedMessage
    }
    
    func jpegData(from buffer: CVPixelBuffer, scale scaleTransform: CGAffineTransform) -> Data? {
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: scaleTransform)
        
        guard let colorSpace = image.colorSpace else {
            return nil
        }
      
        let options: [CIImageRepresentationOption: Float] = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: Constants.jpegQuality]

        return SampleUploader.imageContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
    }
}

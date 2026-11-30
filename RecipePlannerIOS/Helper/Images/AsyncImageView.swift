//
//  AsyncImageView.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 17/11/2025.
//

import SwiftUI
import UIKit

@MainActor
final class AsyncImageMemoryCache {
    static let shared = AsyncImageMemoryCache()

    private final class ImageDataRequest {
        let task: Task<Data, Error>
        var waiterCount = 0

        init(task: Task<Data, Error>) {
            self.task = task
        }
    }

    private static let pixelBuckets = [160, 384, 768, 1_152, 2_048]

    private let imageCache = NSCache<NSString, UIImage>()
    private let sourceDataCache = NSCache<NSString, NSData>()
    private var inFlightData: [String: ImageDataRequest] = [:]

    private init() {
        imageCache.countLimit = 80
        imageCache.totalCostLimit = 48 * 1024 * 1024
        sourceDataCache.countLimit = 8
        sourceDataCache.totalCostLimit = 16 * 1024 * 1024
    }

    func image(
        sourceKey: String,
        storedPathOrURL: String,
        maxPixelDimension: Int,
        storageManager: StorageManager
    ) async throws -> UIImage {
        let requestedDimension = Self.pixelBuckets.first { maxPixelDimension <= $0 }
            ?? Self.pixelBuckets[Self.pixelBuckets.count - 1]
        let imageKey = "\(sourceKey)#\(requestedDimension)" as NSString
        if let cachedImage = imageCache.object(forKey: imageKey) {
            return cachedImage
        }

        let sourceData: Data
        if let cachedData = sourceDataCache.object(forKey: sourceKey as NSString) {
            sourceData = cachedData as Data
        } else {
            let request: ImageDataRequest
            if let existingRequest = inFlightData[sourceKey] {
                request = existingRequest
            } else {
                let task = Task {
                    try await storageManager.loadImageData(from: storedPathOrURL)
                }
                request = ImageDataRequest(task: task)
                inFlightData[sourceKey] = request
            }
            request.waiterCount += 1
            defer {
                request.waiterCount -= 1
                if request.waiterCount == 0, inFlightData[sourceKey] === request {
                    inFlightData[sourceKey] = nil
                }
            }

            sourceData = try await request.task.value
            guard inFlightData[sourceKey] === request, !Task.isCancelled else {
                throw CancellationError()
            }
            sourceDataCache.setObject(
                sourceData as NSData,
                forKey: sourceKey as NSString,
                cost: sourceData.count
            )
        }

        guard !Task.isCancelled else { throw CancellationError() }
        let loadedImage = try await UserImageProcessor.downsampledImage(
            from: sourceData,
            maxPixelDimension: requestedDimension
        )
        guard !Task.isCancelled else { throw CancellationError() }

        let cost = loadedImage.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        imageCache.setObject(loadedImage, forKey: imageKey, cost: cost)
        return loadedImage
    }

    func removeImage(for sourceKey: String) {
        for dimension in Self.pixelBuckets {
            imageCache.removeObject(forKey: "\(sourceKey)#\(dimension)" as NSString)
        }
        sourceDataCache.removeObject(forKey: sourceKey as NSString)
        inFlightData.removeValue(forKey: sourceKey)?.task.cancel()
    }
}

private struct AsyncImageRequestKey: Hashable {
    let urlString: String
    let maxPixelDimension: Int
}

struct AsyncImageView: View {
    let urlString: String
    let maxPixelDimension: Int

    @Environment(StorageManager.self) private var storageManager
    @State private var image: UIImage?
    @State private var isLoading = true

    init(urlString: String, maxPixelDimension: Int = 1_024) {
        self.urlString = urlString
        self.maxPixelDimension = maxPixelDimension
    }

    var body: some View {
        Group {
            if isLoading {
                Color.gray.opacity(0.1)
                    .overlay(ProgressView())
            } else if let image {
                Image(uiImage: image)
                    .resizable()
            } else {
                Image(systemName: "photo.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundColor(.gray)
            }
        }
        .task(id: AsyncImageRequestKey(urlString: urlString, maxPixelDimension: maxPixelDimension)) {
            await loadImage()
        }
    }

    @MainActor
    private func loadImage() async {
        image = nil
        isLoading = true
        do {
            let sourceKey = try storageManager.imageCacheKey(for: urlString)
            let loadedImage = try await AsyncImageMemoryCache.shared.image(
                sourceKey: sourceKey,
                storedPathOrURL: urlString,
                maxPixelDimension: maxPixelDimension,
                storageManager: storageManager
            )
            guard !Task.isCancelled else { return }
            image = loadedImage
            isLoading = false
        } catch {
            guard !Task.isCancelled else { return }
            image = nil
            isLoading = false
        }
    }
}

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

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 80
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func insert(_ image: UIImage, for key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func removeImage(for key: String) {
        cache.removeObject(forKey: key as NSString)
    }
}

struct AsyncImageView: View {
    let urlString: String

    private let thumbnailMaxPixelDimension = 1_024
    @State private var image: UIImage?
    @State private var isLoading: Bool = true
    @State private var storageManager = StorageManager()
    
    var body: some View {
        Group {
            if isLoading {
                Color.gray.opacity(0.1)
                    .overlay(ProgressView())
            } else if let image = image {
                Image(uiImage: image)
                    .resizable()
            } else {
                Image(systemName: "photo.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundColor(.gray)
            }
        }
        .task(id: urlString) {
            await loadImage()
        }
    }
    
    @MainActor
    private func loadImage() async {
        if let cachedImage = AsyncImageMemoryCache.shared.image(for: urlString) {
            image = cachedImage
            isLoading = false
            return
        }

        image = nil
        isLoading = true
        do {
            let data = try await storageManager.loadImageData(from: urlString)
            guard !Task.isCancelled else { return }
            let thumbnailData = try await UserImageProcessor.prepareJPEGData(
                from: data,
                maxPixelDimension: thumbnailMaxPixelDimension
            )
            guard !Task.isCancelled else { return }
            guard let loadedImage = UIImage(data: thumbnailData) else {
                throw UserImageProcessingError.invalidImage
            }
            AsyncImageMemoryCache.shared.insert(loadedImage, for: urlString)
            image = loadedImage
            isLoading = false
        } catch {
            guard !Task.isCancelled else { return }
            image = nil
            isLoading = false
        }
    }
}

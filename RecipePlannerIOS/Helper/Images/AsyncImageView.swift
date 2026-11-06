//
//  AsyncImageView.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 17/11/2025.
//

import SwiftUI
import UIKit
import FirebaseStorage

struct AsyncImageView: View {
    let urlString: String
    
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
    
    private func loadImage() async {
        do {
            let data = try await storageManager.loadImageData(from: urlString)
            if let loadedImage = UIImage(data: data) {
                image = loadedImage
            }
            isLoading = false
        } catch {
            image = nil
            isLoading = false
        }
    }
}

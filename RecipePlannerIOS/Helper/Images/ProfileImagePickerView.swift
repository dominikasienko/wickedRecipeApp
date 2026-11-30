//
//  ProfileImagePickerView.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 15/11/2025.
//

import SwiftUI
import PhotosUI
import UIKit

struct ProfileImagePickerView: View {
    @State private var selectedItem: PhotosPickerItem?
    @State private var imageLoadRequestID = UUID()
    
    @Binding var profileImage: UIImage?
    @Binding var profileImageData: Data?
    @Binding var profileImageURL: String?
    var onImageSelected: () -> Void = {}
    var onImageRemoved: () -> Void = {}
    
    let defaultIcon = Image(systemName: "person.circle.fill")

    var body: some View {
        VStack {
            if let newImage = profileImage {
                Image(uiImage: newImage)
                    .resizable().scaledToFill()
                    .frame(width: 100, height: 100).clipShape(Circle())
            } else if let urlString = profileImageURL {
                AsyncImageView(urlString: urlString, maxPixelDimension: 384)
                    .scaledToFill()
                    .frame(width: 100, height: 100).clipShape(Circle())
            } else {
                defaultIcon
                    .resizable()
                    .scaledToFit()
                    .frame(width: 100, height: 100)
                    .foregroundStyle(.gray.opacity(0.4))
            }
            
            HStack(spacing: 20) {
                PhotosPicker(selection: $selectedItem, matching: .images) {
                    Text("Change photo")
                }
                .onChange(of: selectedItem) { _, newValue in
                    guard let newValue else { return }
                    let requestID = UUID()
                    imageLoadRequestID = requestID
                    Task { @MainActor in
                        guard let sourceData = try? await newValue.loadTransferable(type: Data.self),
                              imageLoadRequestID == requestID,
                              !Task.isCancelled,
                              let preparedData = try? await UserImageProcessor.prepareJPEGData(
                                from: sourceData,
                                maxPixelDimension: 1_024
                              ),
                              imageLoadRequestID == requestID,
                              !Task.isCancelled,
                              let image = UIImage(data: preparedData) else {
                            guard imageLoadRequestID == requestID else { return }
                            selectedItem = nil
                            return
                        }

                        profileImage = image
                        profileImageData = preparedData
                        profileImageURL = nil
                        onImageSelected()
                    }
                }
                
                if profileImage != nil || profileImageURL != nil {
                    Button("Delete photo") {
                        profileImage = nil
                        profileImageData = nil
                        profileImageURL = nil
                        selectedItem = nil
                        imageLoadRequestID = UUID()
                        onImageRemoved()
                    }
                    .tint(.red)
                }
            }
        }
        .padding(.vertical)
    }
}

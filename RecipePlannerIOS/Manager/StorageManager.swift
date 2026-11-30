//
//  StorageManager.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 15/11/2025.
//

import Foundation
import FirebaseStorage
import FirebaseAuth
import Observation

/// Zarządza operacjami przesyłania, pobierania i usuwania plików (obrazów) w Firebase Storage.
@Observable
class StorageManager {
    
    private func storage() -> Storage {
        return Storage.storage()
    }
    
    /// Definicje błędów specyficzne dla operacji Storage.
    enum StorageError: Error {
        case invalidImageFormat
        case imageTooLarge
        case missingUserId
        case ownershipMismatch
    }

    func uploadImage(data: Data, path: String) async throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw StorageError.missingUserId
        }
        guard path == "users/\(uid)/profile.jpg"
                || path.hasPrefix("user_recipes/\(uid)/") else {
            throw StorageError.ownershipMismatch
        }
        guard !data.isEmpty, data.count <= 5 * 1024 * 1024 else {
            throw StorageError.imageTooLarge
        }
        
        let imageRef = storage().reference().child(path)
        let storedPath = imageRef.fullPath
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let _ = try await imageRef.putDataAsync(data, metadata: metadata)
        await MainActor.run {
            AsyncImageMemoryCache.shared.removeImage(for: storedPath)
        }
        return storedPath
    }
    
    // REMOVED: unused function uploadRecipeImage(image:recipeId:)
    
    func uploadProfileImage(data: Data, userId: String) async throws -> String {
        guard Auth.auth().currentUser?.uid == userId else {
            throw StorageError.ownershipMismatch
        }
        let path = "users/\(userId)/profile.jpg"
        return try await uploadImage(data: data, path: path)
    }
    
    private func reference(for storedPathOrURL: String) throws -> StorageReference {
        let reference: StorageReference
        if storedPathOrURL.hasPrefix("gs://") || storedPathOrURL.hasPrefix("https://") {
            reference = storage().reference(forURL: storedPathOrURL)
        } else {
            reference = storage().reference().child(storedPathOrURL)
        }
        guard let uid = Auth.auth().currentUser?.uid else { throw StorageError.missingUserId }
        let fullPath = reference.fullPath
        guard fullPath == "users/\(uid)/profile.jpg"
                || fullPath.hasPrefix("user_recipes/\(uid)/") else {
            throw StorageError.ownershipMismatch
        }
        return reference
    }

    /// Returns the canonical, owner-validated Storage path used as the local cache key.
    func imageCacheKey(for storedPathOrURL: String) throws -> String {
        try reference(for: storedPathOrURL).fullPath
    }

    /// Loads private image bytes through the authenticated Firebase Storage SDK.
    /// Legacy download URLs are resolved to their Storage object and still use this
    /// authenticated read, so the URL's bearer token is not used to fetch the image.
    func loadImageData(from storedPathOrURL: String) async throws -> Data {
        let imageRef = try reference(for: storedPathOrURL)
        return try await withCheckedThrowingContinuation { continuation in
            imageRef.getData(maxSize: 5 * 1024 * 1024) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: StorageError.invalidImageFormat)
                }
            }
        }
    }

    func deleteImage(from storedPathOrURL: String) async throws {
        let storageRef = try reference(for: storedPathOrURL)
        
        do {
            try await storageRef.delete()
        } catch let error as NSError where error.code == StorageErrorCode.objectNotFound.rawValue {
            print("StorageManager.deleteImage: File not found (expected).")
        } catch {
            throw error
        }
        await MainActor.run {
            AsyncImageMemoryCache.shared.removeImage(for: storageRef.fullPath)
        }
    }

    /// Deletes only the recipe's owner-scoped, deterministic image path.
    func deleteRecipeImage(userId: String, recipeId: String) async throws {
        guard Auth.auth().currentUser?.uid == userId,
              !recipeId.isEmpty,
              !recipeId.contains("/"),
              recipeId.range(of: "^[A-Za-z0-9_-]{1,160}$", options: .regularExpression) != nil else {
            throw StorageError.ownershipMismatch
        }

        let imageRef = storage().reference()
            .child("user_recipes/\(userId)/\(recipeId).jpg")
        let storedPath = imageRef.fullPath
        do {
            try await imageRef.delete()
        } catch let error as NSError where error.code == StorageErrorCode.objectNotFound.rawValue {
            // A recipe without an uploaded image is already clean.
        }
        await MainActor.run {
            AsyncImageMemoryCache.shared.removeImage(for: storedPath)
        }
    }
    
    /// Usuwa zdjęcie profilowe użytkownika na podstawie jego userId.
    func deleteProfileImage(userId: String) async throws {
        guard Auth.auth().currentUser?.uid == userId else {
            throw StorageError.ownershipMismatch
        }

        let path = "users/\(userId)/profile.jpg"
        let profileRef = storage().reference().child(path)
        
        do {
            try await profileRef.delete()
        } catch let error as NSError where error.code == StorageErrorCode.objectNotFound.rawValue {
            // Ignorujemy błąd, jeśli plik profilowy nie istnieje
        } catch {
            throw error
        }
        await MainActor.run {
            AsyncImageMemoryCache.shared.removeImage(for: path)
        }
    }
}

import Foundation

// Convenience wiring stays with adapters; Core accepts only explicit ports.
extension SyncPapers {
    init(upstream: any SchoolPaperFetching, repository: any PaperStoring, credentialStore: any CredentialStoring) {
        self.init(upstream: upstream, repository: repository, credentialStore: credentialStore, authentication: SchoolAPIClient())
    }
}

extension DownloadPaperContent {
    init(upstream: any PaperContentFetching, contentStore: any PaperContentStoring,
         images: any PaperImageStoring, credentials: any CredentialStoring) {
        self.init(upstream: upstream, contentStore: contentStore, images: images,
                  credentials: credentials, authentication: SchoolAPIClient())
    }
}

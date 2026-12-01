// Raise a support ticket from the phone.
//
// The phone is where people actually hit a problem, so this form is built around getting a screenshot in
// with two taps — camera or library — and otherwise asks only what routes the ticket: what kind of thing
// it is, which part of the product, and where they saw it.
//
// Screenshots upload first and the ticket is created with them attached, so a ticket never exists with its
// evidence missing. If the upload fails the ticket is not raised and the person is told why, rather than
// silently losing the images they chose.

import SwiftUI
import UIKit
import Combine

struct RaiseTicketView: View {
    /// Called with the created ticket so the list can show it straight away.
    let onRaised: (SupportTicket) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var subject = ""
    @State private var category: TicketCategory = .issue
    @State private var platforms: Set<TicketPlatform> = [.ios]
    @State private var area: TicketArea?
    @State private var priority: TicketPriority = .normal
    @State private var descriptionText = ""
    @State private var shots: [UIImage] = []
    @State private var touched = false
    @State private var saving = false
    @State private var uploading = false
    @State private var serverError = ""
    @State private var shotProblem = ""
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var picked: UIImage?

    private var subjectProblem: String? { SupportForm.subjectProblem(subject) }
    private var descriptionProblem: String? { SupportForm.descriptionProblem(descriptionText) }
    private var canSubmit: Bool { subjectProblem == nil && descriptionProblem == nil && !saving && !uploading }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("e.g. Attendance not syncing for the Pune team", text: $subject, axis: .vertical)
                        .lineLimit(1...3)
                    if touched, let problem = subjectProblem {
                        Text(problem).font(.caption).foregroundColor(Brand.red)
                    }
                } header: { Text("Subject") }

                Section {
                    Picker("What is this about?", selection: $category) {
                        ForEach(TicketCategory.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Priority", selection: $priority) {
                        ForEach(TicketPriority.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("Which part of Kinematic?", selection: Binding(
                        get: { area },
                        set: { area = $0 }
                    )) {
                        Text("Not sure").tag(TicketArea?.none)
                        ForEach(TicketArea.allCases, id: \.self) { Text($0.label).tag(TicketArea?.some($0)) }
                    }
                } header: { Text("Type") } footer: {
                    Text("Picking the area helps us route it to the right person.")
                }

                if category.asksPlatform {
                    Section {
                        ForEach(TicketPlatform.selectable, id: \.self) { platform in
                            Button {
                                if platforms.contains(platform) { platforms.remove(platform) } else { platforms.insert(platform) }
                            } label: {
                                HStack {
                                    Text(platform.label).foregroundColor(.primary)
                                    Spacer()
                                    if platforms.contains(platform) {
                                        Image(systemName: "checkmark").foregroundColor(Brand.red)
                                    }
                                }
                            }
                        }
                    } header: { Text("Where did you see it?") } footer: {
                        Text("Pick every platform it happens on — it tells us whether it's the app or the server.")
                    }
                }

                Section {
                    TextField("What happened, and what you expected instead.", text: $descriptionText, axis: .vertical)
                        .lineLimit(4...10)
                    if touched, let problem = descriptionProblem {
                        Text(problem).font(.caption).foregroundColor(Brand.red)
                    }
                } header: { Text("Details") }

                Section {
                    if !shots.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(shots.enumerated()), id: \.offset) { index, image in
                                    ZStack(alignment: .topTrailing) {
                                        Image(uiImage: image)
                                            .resizable().scaledToFill()
                                            .frame(width: 76, height: 76)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Brand.rule, lineWidth: 1))
                                        Button {
                                            shots.remove(at: index)
                                            shotProblem = ""
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 16))
                                                .foregroundStyle(.white, Color.black.opacity(0.55))
                                        }
                                        .offset(x: 5, y: -5)
                                        .accessibilityLabel("Remove screenshot \(index + 1)")
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    HStack(spacing: 14) {
                        if ImagePicker.isCameraAvailable {
                            Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                        }
                        Button { showLibrary = true } label: { Label("Screenshot", systemImage: "photo.on.rectangle") }
                    }
                    .disabled(shots.count >= SupportAttachmentLimits.maxCount)
                    if !shotProblem.isEmpty {
                        Text(shotProblem).font(.caption).foregroundColor(Brand.red)
                    }
                } header: { Text("Screenshots") } footer: {
                    Text("Up to \(SupportAttachmentLimits.maxCount). A screenshot of the screen you're on is the single most useful thing you can add.")
                }

                if !serverError.isEmpty {
                    Section {
                        Text(serverError).font(.footnote).foregroundColor(Brand.red)
                    }
                }
            }
            .navigationTitle("Raise a ticket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving || uploading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(uploading ? "Uploading…" : (saving ? "Raising…" : "Raise")) { Task { await submit() } }
                        .disabled(saving || uploading)
                }
            }
            .sheet(isPresented: $showCamera) {
                ImagePicker(image: $picked, sourceType: .camera, cameraDevice: .rear)
            }
            .sheet(isPresented: $showLibrary) {
                ImagePicker(image: $picked, sourceType: .photoLibrary)
            }
            .onChange(of: picked) { _, image in
                guard let image = image else { return }
                addShot(image)
                picked = nil
            }
        }
    }

    private func addShot(_ image: UIImage) {
        guard shots.count < SupportAttachmentLimits.maxCount else {
            shotProblem = "You can attach up to \(SupportAttachmentLimits.maxCount) images."
            return
        }
        shots.append(image)
        shotProblem = ""
    }

    private func submit() async {
        touched = true
        guard canSubmit else { return }
        serverError = ""
        saving = true
        defer { saving = false }

        // Upload first: a ticket should carry its screenshots from the moment it exists, and a failed upload
        // must not leave a ticket that quietly lost them.
        var uploaded: [SupportAPI.UploadedAttachment] = []
        if !shots.isEmpty {
            uploading = true
            let encoded = shots.compactMap { SupportImage.jpegForUpload($0) }
            do {
                uploaded = try await SupportAPI.shared.upload(screenshots: encoded)
            } catch {
                uploading = false
                serverError = error.localizedDescription
                return
            }
            uploading = false
        }

        let chosen = category.asksPlatform ? platforms.map(\.rawValue).sorted() : []
        let ticket = SupportAPI.NewTicket(
            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
            description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category.rawValue,
            priority: priority.rawValue,
            platforms: chosen,
            area: area?.rawValue,
            attachments: uploaded
        )
        do {
            let raised = try await SupportAPI.shared.raise(ticket)
            onRaised(raised)
            dismiss()
        } catch {
            serverError = error.localizedDescription
        }
    }
}

// MARK: - Image preparation

enum SupportImage {
    /// The longest edge an uploaded screenshot keeps. A phone screenshot is readable well below its native
    /// size, and this keeps a burst of five inside the server's 8 MB-per-file cap with room to spare.
    static let maxEdge: CGFloat = 1600

    /// A screenshot as JPEG bytes, downscaled and, if it is still too big, compressed harder. Returns nil
    /// only if the image cannot be encoded at all, in which case the caller simply drops it.
    static func jpegForUpload(_ image: UIImage) -> Data? {
        let scaled = downscaled(image, maxEdge: maxEdge)
        for quality in [CGFloat(0.8), 0.6, 0.45, 0.3] {
            if let data = scaled.jpegData(compressionQuality: quality), data.count <= SupportAttachmentLimits.maxBytes {
                return data
            }
        }
        // Last resort: whatever the hardest compression gives, which the server will reject if still too big
        // — and then says so, which is better than dropping the evidence silently.
        return scaled.jpegData(compressionQuality: 0.2)
    }

    static func downscaled(_ image: UIImage, maxEdge: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxEdge, longest > 0 else { return image }
        let ratio = maxEdge / longest
        let target = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }
}

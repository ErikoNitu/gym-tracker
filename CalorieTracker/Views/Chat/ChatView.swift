import PhotosUI
import SwiftData
import SwiftUI

struct ChatView: View {
    @Environment(CoachService.self) private var coach
    @Query(sort: \ChatMessage.createdAt) private var messages: [ChatMessage]
    @Query(sort: \FoodEntry.createdAt, order: .reverse) private var allFoods: [FoodEntry]

    @State private var draft = ""
    @State private var pendingImage: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showSettings = false
    @State private var showNewChatConfirm = false
    @State private var hasAPIKey = Keychain.apiKey != nil
    @FocusState private var composerFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TodayDashboard()
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                if !hasAPIKey {
                    apiKeyBanner
                }

                messageList
                composer
            }
            .navigationTitle("Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    quickRelogMenu
                    Button("New chat", systemImage: "square.and.pencil") { showNewChatConfirm = true }
                        .disabled(messages.isEmpty || coach.isSending)
                }
            }
            .confirmationDialog("Start a new chat?", isPresented: $showNewChatConfirm, titleVisibility: .visible) {
                Button("New chat", role: .destructive) { coach.resetConversation() }
            } message: {
                Text("Clears this conversation. Everything you've logged stays in your diary.")
            }
            .sheet(isPresented: $showSettings, onDismiss: { hasAPIKey = Keychain.apiKey != nil }) {
                SettingsView()
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        pendingImage = image
                    }
                    photoItem = nil
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker(image: $pendingImage)
                    .ignoresSafeArea()
            }
            .task { coach.startNewConversationIfStale() }
        }
    }

    // MARK: - Subviews

    private var apiKeyBanner: some View {
        Button { showSettings = true } label: {
            Label("Add your Anthropic API key in Settings to start", systemImage: "key.fill")
                .font(.footnote.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.orange.opacity(0.15), in: .rect(cornerRadius: 12))
                .foregroundStyle(.orange)
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if messages.isEmpty {
                        EmptyChatView { suggestion in
                            draft = suggestion
                            composerFocused = true
                        }
                    }
                    ForEach(messages) { message in
                        MessageRow(message: message)
                            .id(message.id)
                    }
                    if coach.isSending {
                        TypingIndicator()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("typing")
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { scrollToBottom(proxy, animated: false) }
            .onChange(of: messages.count) { scrollToBottom(proxy) }
            .onChange(of: coach.isSending) { scrollToBottom(proxy) }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Menu {
                Button("Photo Library", systemImage: "photo.on.rectangle") { showPhotoPicker = true }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo", systemImage: "camera") { showCamera = true }
                }
            } label: {
                Image(systemName: "camera.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .accessibilityLabel("Attach photo")

            VStack(alignment: .leading, spacing: 8) {
                if let pendingImage {
                    ZStack(alignment: .topTrailing) {
                        Image(uiImage: pendingImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 72, height: 72)
                            .clipShape(.rect(cornerRadius: 10))
                        Button {
                            self.pendingImage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Remove photo")
                    }
                }
                TextField("What did you eat or train?", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))

            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
            }
            .disabled(!canSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var quickRelogMenu: some View {
        Menu {
            let recents = recentFoods
            if recents.isEmpty {
                Text("Foods you log will appear here")
            } else {
                Section("Quick re-log for today") {
                    ForEach(recents) { food in
                        Button {
                            coach.quickRelog(food)
                        } label: {
                            Text(food.name)
                            Text("\(food.quantity.isEmpty ? "" : food.quantity + " · ")\(food.calories.kcalText) kcal")
                        }
                    }
                }
            }
        } label: {
            Label("Quick re-log", systemImage: "arrow.counterclockwise.circle")
        }
    }

    // MARK: - Helpers

    /// Most recent distinct foods, for one-tap re-logging.
    private var recentFoods: [FoodEntry] {
        var seen = Set<String>()
        var result: [FoodEntry] = []
        for food in allFoods.prefix(300) where seen.insert(food.name.lowercased()).inserted {
            result.append(food)
            if result.count == 12 { break }
        }
        return result
    }

    private var canSend: Bool {
        !coach.isSending && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pendingImage != nil)
    }

    private func send() {
        guard canSend else { return }
        let text = draft
        let image = pendingImage
        draft = ""
        pendingImage = nil
        Task { await coach.send(text: text, image: image) }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let target: AnyHashable? = coach.isSending ? AnyHashable("typing") : messages.last.map { AnyHashable($0.id) }
        guard let target else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .bottom) }
        } else {
            proxy.scrollTo(target, anchor: .bottom)
        }
    }
}

// MARK: - Message row

struct MessageRow: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                if let data = message.imageData, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 220)
                        .clipShape(.rect(cornerRadius: 14))
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.accentColor, in: .rect(cornerRadius: 18))
                        .foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)

        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    Text(markdown(message.text))
                        .textSelection(.enabled)
                }
                if let summary = message.logSummary {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(summary.components(separatedBy: "\n"), id: \.self) { line in
                            Label(line, systemImage: "checkmark.circle.fill")
                                .font(.footnote)
                        }
                    }
                    .foregroundStyle(.green)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.green.opacity(0.1), in: .rect(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 32)

        case .error:
            Label(message.text, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.red.opacity(0.1), in: .rect(cornerRadius: 12))

        case .note:
            Label(message.text, systemImage: "arrow.counterclockwise")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

// MARK: - Empty state & typing

struct EmptyChatView: View {
    let onPick: (String) -> Void

    private let suggestions = [
        "I had 2 scrambled eggs, toast with butter and a latte for breakfast",
        "Gym today: bench press 4x8 at 80kg, incline DB press 3x10 at 30kg, triceps pushdowns 3x12",
        "How much protein should I eat to build muscle?",
        "Remove the latte I logged this morning",
    ]

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "fork.knife.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Hi! Tell me what you ate or how you trained, or send a photo of your meal. I'll estimate it and log it for you.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            VStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button { onPick(suggestion) } label: {
                        Text(suggestion)
                            .font(.subheadline)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 24)
    }
}

struct TypingIndicator: View {
    @State private var animating = false

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { index in
                Circle()
                    .frame(width: 8, height: 8)
                    .opacity(animating ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.2), value: animating)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
        .onAppear { animating = true }
        .accessibilityLabel("Coach is thinking")
    }
}

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.image = info[.originalImage] as? UIImage
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

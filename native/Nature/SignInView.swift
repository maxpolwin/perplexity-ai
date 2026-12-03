import SwiftUI

/// Paste the emailed Perplexity sign-in link. The text is validated by `MagicLink` before loading,
/// is never logged, and is cleared as soon as it is used.
struct SignInView: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var warning: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("A sign-in link has been sent to your email address.")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open the Perplexity login email.")
                    Text("2. Copy the link behind the \"Sign In\" button (touch and hold, or right-click).")
                    Text("3. Paste it below and tap Sign in.")
                }
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)

                TextField("Paste sign-in link", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit(submit)

                HStack(spacing: 12) {
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first {
                            text = pasted
                            warning = nil
                        }
                    }
                    Button("Sign in", systemImage: "arrow.right.circle.fill", action: submit)
                        .buttonStyle(.borderedProminent)
                        .disabled(text.isEmpty)
                }

                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Sign in")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        text = ""
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 340)
        #endif
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func submit() {
        guard let url = MagicLink.validated(text) else {
            Log.auth.notice("Rejected pasted sign-in link")
            warning = "This is not a Perplexity sign-in link. It must start with https://www.perplexity.ai/api/auth/callback/email."
            return
        }
        text = ""
        warning = nil
        model.load(url)
        dismiss()
    }
}

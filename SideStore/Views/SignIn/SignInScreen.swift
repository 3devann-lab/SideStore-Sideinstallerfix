//
//  SignInScreen.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

final class SignInScreenModel: ObservableObject {
    @Published var appleID = ""
    @Published var password = ""
    @Published var isWorking = false
    @Published var didSucceed = false
    @Published var step = 0
    @Published var detail = ""
    @Published var attempt = 1
    @Published var retryMessage: String?

    var onSubmit: ((String, String) -> Void)?

    var canSubmit: Bool {
        !isWorking && !didSucceed
            && !appleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    func submit() {
        guard canSubmit else { return }
        isWorking = true
        retryMessage = nil
        step = 0
        onSubmit?(appleID.trimmingCharacters(in: .whitespacesAndNewlines), password)
    }

    func apply(_ userInfo: [AnyHashable: Any]?) {
        if let done = userInfo?[SignInProgress.doneKey] as? Bool, !done {
            didSucceed = false
            isWorking = false
            reset()
            return
        }
        guard let userInfo, let step = userInfo[SignInProgress.stepKey] as? Int else {
            if didSucceed {
                self.step = SignInProgress.Step.allCases.count + 1
                retryMessage = nil
            } else if !isWorking {
                reset()
            }
            return
        }
        self.step = step
        self.attempt = userInfo[SignInProgress.attemptKey] as? Int ?? 1
        if let detail = userInfo[SignInProgress.detailKey] as? String {
            self.detail = detail
        }
        self.retryMessage = userInfo[SignInProgress.retryKey] as? String
    }

    var isComplete: Bool {
        didSucceed && step > SignInProgress.Step.allCases.count
    }

    func finish(success: Bool) {
        isWorking = false
        didSucceed = success
        if success {
            step = max(step, SignInProgress.Step.teams.rawValue)
            retryMessage = nil
        } else {
            reset()
        }
    }

    private func reset() {
        step = 0
        detail = ""
        attempt = 1
        retryMessage = nil
    }
}

struct SignInScreen: View {
    @ObservedObject var model: SignInScreenModel

    private enum Field { case appleID, password }
    @FocusState private var focus: Field?

    init(model: SignInScreenModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            SideStoreBackground()

            ScrollView {
                VStack(spacing: 28) {
                    header
                    fields
                    signInButton
                    if model.isWorking || model.didSucceed {
                        progressCard
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    footer
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 40)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: model.isWorking)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: model.step)
        .animation(.easeInOut, value: model.didSucceed)
    }

    private var header: some View {
        VStack(spacing: 14) {
            Image("SideStore")
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Color.sideStorePrimary.opacity(0.5), radius: 24, y: 10)

            Text(NSLocalizedString("Sign in with Apple ID", comment: ""))
                .font(.system(.title, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)

            Text(NSLocalizedString("Your Apple ID is only sent to Apple. SideStore uses it to sign apps for this device.", comment: ""))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle")
                    .foregroundColor(.sideStorePrimary)
                    .frame(width: 24)
                TextField(NSLocalizedString("Apple ID", comment: ""), text: $model.appleID)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .submitLabel(.next)
                    .focused($focus, equals: .appleID)
                    .onSubmit { focus = .password }
            }
            .padding(16)

            Divider().padding(.leading, 52)

            HStack(spacing: 12) {
                Image(systemName: "key.fill")
                    .foregroundColor(.sideStorePrimary)
                    .frame(width: 24)
                SecureField(NSLocalizedString("Password", comment: ""), text: $model.password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focus, equals: .password)
                    .onSubmit {
                        focus = nil
                        model.submit()
                    }
            }
            .padding(16)
        }
        .glassCard(cornerRadius: 20)
        .disabled(model.isWorking || model.didSucceed)
    }

    private var signInButton: some View {
        SwiftUI.Button {
            focus = nil
            model.submit()
        } label: {
            HStack(spacing: 10) {
                if model.isWorking {
                    ProgressView().progressViewStyle(.circular).tint(.white)
                } else if model.isComplete {
                    Image(systemName: "checkmark.circle.fill")
                } else if model.didSucceed {
                    ProgressView().progressViewStyle(.circular).tint(.white)
                }
                Text(buttonTitle)
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
        }
        .glassButton(prominent: true)
        .disabled(!model.canSubmit)
        .opacity(model.canSubmit || model.isWorking || model.didSucceed ? 1 : 0.6)
    }

    private var buttonTitle: String {
        if model.isComplete { return NSLocalizedString("Signed In", comment: "") }
        if model.didSucceed { return NSLocalizedString("Finishing Setup…", comment: "") }
        if model.isWorking { return NSLocalizedString("Signing In…", comment: "") }
        return NSLocalizedString("Sign In", comment: "")
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(SignInProgress.Step.allCases, id: \.rawValue) { step in
                    Capsule()
                        .fill(color(for: step))
                        .frame(height: 6)
                }
            }

            ForEach(SignInProgress.Step.allCases, id: \.rawValue) { step in
                HStack(alignment: .top, spacing: 12) {
                    icon(for: step)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title)
                            .font(.subheadline.weight(step.rawValue == currentStep ? .semibold : .regular))
                            .foregroundColor(step.rawValue > currentStep ? .secondary : .primary)
                        if step.rawValue == currentStep {
                            if !model.detail.isEmpty {
                                Text(model.detail)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            if model.attempt > 1 {
                                Text(String(format: NSLocalizedString("Attempt %d of %d", comment: ""), model.attempt, SignInProgress.maxAttempts))
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.orange)
                            }
                            if let retry = model.retryMessage {
                                Text(retry)
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 22)
    }

    private var currentStep: Int {
        max(model.step, model.isWorking ? 1 : 0)
    }

    private func color(for step: SignInProgress.Step) -> Color {
        if step.rawValue < currentStep { return .green }
        if step.rawValue == currentStep { return model.retryMessage == nil ? .sideStorePrimary : .orange }
        return Color.secondary.opacity(0.25)
    }

    @ViewBuilder
    private func icon(for step: SignInProgress.Step) -> some View {
        if step.rawValue < currentStep {
            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
        } else if step.rawValue == currentStep {
            if model.retryMessage != nil {
                Image(systemName: "arrow.clockwise.circle.fill").foregroundColor(.orange)
            } else {
                ProgressView().progressViewStyle(.circular)
            }
        } else {
            Image(systemName: "circle").foregroundColor(.secondary)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Label(NSLocalizedString("Slow sign-ins are retried automatically.", comment: ""), systemImage: "arrow.triangle.2.circlepath")
            Label(NSLocalizedString("Use your Apple ID password, not an app-specific one.", comment: ""), systemImage: "info.circle")
        }
        .font(.footnote)
        .foregroundColor(.secondary)
    }
}
#endif

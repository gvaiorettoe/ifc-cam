//
//  AccountSyncView.swift
//  IFC Cam
//
//  账号与同步（计划 E 客户端；设置页「账号与同步」入口进入）。
//  游客（默认，纯客户端不触网）→ 登录（邮箱验证码 / Sign in with Apple，自愿增强可互绑）；
//  已登录 → 套餐/配额条/手动单选同步/保存状态清单/兑换码/注销（7 天宽限）。
//  版式沿用设置页分组表单骨架；真实服务器联调后置（E3），本页全部走 AccountCenter。
//

import AuthenticationServices
import SwiftUI

struct AccountSyncView: View {
    @Environment(AccountCenter.self) private var account
    @Environment(RollLibrary.self) private var library
    @Environment(NormalPhotoLibrary.self) private var normalPhotos

    @State private var showEmailSignIn = false
    @State private var showSyncPicker = false
    @State private var showRedeem = false
    @State private var showDeleteConfirm = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            accountSection
            if account.isSignedIn {
                syncSection
                planSection
            }
        }
        .navigationTitle("settings.accountSync")
        .sheet(isPresented: $showEmailSignIn) {
            EmailSignInSheet()
                .environment(account)
        }
        .sheet(isPresented: $showSyncPicker) {
            SyncSelectionSheet()
                .environment(account)
                .environment(library)
                .environment(normalPhotos)
        }
        .sheet(isPresented: $showRedeem) {
            RedeemSheet()
                .environment(account)
        }
        .confirmationDialog("account.deleteConfirmTitle", isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("account.deleteConfirm", role: .destructive) {
                Task { try? await account.scheduleDeletion() }
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("account.deleteGraceNote")
        }
        .confirmationDialog("account.actionFailed", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        ), titleVisibility: .visible) {
            Button("common.done") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - 账号

    @ViewBuilder
    private var accountSection: some View {
        Section("account.section") {
            switch account.state {
            case .guest:
                Button { showEmailSignIn = true } label: {
                    Label("account.emailSignIn", systemImage: "envelope")
                }
                .accessibilityIdentifier("account.emailSignIn")
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.email, .fullName]
                } onCompletion: { result in
                    handleApple(result)
                }
                .signInWithAppleButtonStyle(.black)
                .frame(minHeight: 44)
                Text("account.guestNote")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .signedIn, .gracePeriod:
                if let profile = account.profile {
                    LabeledContent("account.plan", value: planTitle(profile.plan))
                    if let email = profile.email {
                        LabeledContent("account.email", value: email)
                    }
                    LabeledContent("account.bindings",
                                   value: profile.bindings.joined(separator: " · "))
                }
                if case .gracePeriod(let until) = account.state {
                    Text("account.graceNote \(until.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("account.cancelDeletion") {
                        Task {
                            do { try await account.cancelDeletion() }
                            catch { errorMessage = "\(error)" }
                        }
                    }
                    .accessibilityIdentifier("account.cancelDeletion")
                } else {
                    Button("account.delete", role: .destructive) {
                        showDeleteConfirm = true
                    }
                    .accessibilityIdentifier("account.delete")
                }
                Button("account.signOut", role: .destructive) {
                    Task { await account.signOut() }
                }
                .accessibilityIdentifier("account.signOut")
            }
        }
    }

    // MARK: - 同步（手动单选；保存状态可见）

    private var syncSection: some View {
        Section("account.syncSection") {
            Button { showSyncPicker = true } label: {
                Label("account.syncNow", systemImage: "arrow.triangle.2.circlepath")
            }
            .accessibilityIdentifier("account.syncNow")
            let counts = account.syncStatusCounts
            LabeledContent("account.syncStatus") {
                Text("account.syncCounts \(counts.pending) \(counts.uploaded) \(counts.failed)")
                    .font(.caption)
            }
            if !account.syncStatusList.isEmpty {
                ForEach(account.syncStatusList, id: \.uuid) { record in
                    LabeledContent(record.kind) {
                        Text("account.syncItem \(record.status) \(record.version)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 套餐

    private var planSection: some View {
        Section("account.planSection") {
            if let quota = account.quota {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: quota.capBytes > 0
                                 ? Double(quota.usedBytes) / Double(quota.capBytes) : 0)
                    Text("account.quota \(quota.usedBytes) \(quota.capBytes)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Button { showRedeem = true } label: {
                Label("account.redeem", systemImage: "ticket")
            }
            .accessibilityIdentifier("account.redeem")
        }
    }

    // MARK: - 动作

    private func handleApple(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else { return }
            let name = [credential.fullName?.givenName, credential.fullName?.familyName]
                .compactMap { $0 }.joined(separator: " ")
            Task {
                do { try await account.signInWithApple(identityToken: token, fullName: name.isEmpty ? nil : name) }
                catch { errorMessage = "\(error)" }
            }
        case .failure:
            break  // 用户取消：安静
        }
    }

    private func planTitle(_ plan: String) -> String {
        switch plan {
        case "standard": return String(localized: "account.planStandard")
        case "pro": return String(localized: "account.planPro")
        default: return String(localized: "account.planFree")
        }
    }
}

// MARK: - 邮箱验证码登录

private struct EmailSignInSheet: View {
    @Environment(AccountCenter.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var isWorking = false
    @State private var failed = false
    #if DEBUG
    /// 服务端 DEV_MODE 下发的明文验证码（本地联调/真机验收读取；生产恒 nil）。
    @State private var devCode: String?
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("account.emailPlaceholder", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if codeSent {
                    Section {
                        TextField("account.codePlaceholder", text: $code)
                            .keyboardType(.numberPad)
                    }
                    #if DEBUG
                    // dev 验证码回显（服务端 DEV_MODE 下发时）：真机验收/本地联调读取，
                    // 生产服务端不下发 devCode，本段自然不显示。
                    if let devCode {
                        Section {
                            Text("dev 验证码：\(devCode)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("account.devCode")
                        }
                    }
                    #endif
                }
            }
            .navigationTitle("account.emailSignIn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // 对勾（见 TopBarButtons.swift）；旁白仍读「发送验证码 / 验证并登录」
                    Button {
                        Task { await step() }
                    } label: {
                        ConfirmToolbarLabel(title: codeSent ? "account.verify" : "account.sendCode")
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("account.emailNext")
                }
            }
            .confirmationDialog("account.actionFailed", isPresented: $failed,
                                titleVisibility: .visible) {
                Button("common.done") {}
            }
        }
    }

    private func step() async {
        isWorking = true
        defer { isWorking = false }
        do {
            if !codeSent {
                #if DEBUG
                devCode = try await account.requestEmailCode(email: email)
                #else
                _ = try await account.requestEmailCode(email: email)
                #endif
                codeSent = true
            } else {
                try await account.verifyEmail(email: email, code: code)
                dismiss()
            }
        } catch {
            failed = true
        }
    }
}

// MARK: - 手动单选同步（挑选卷/照片）

private struct SyncSelectionSheet: View {
    @Environment(AccountCenter.self) private var account
    @Environment(RollLibrary.self) private var library
    @Environment(NormalPhotoLibrary.self) private var normalPhotos
    @Environment(\.dismiss) private var dismiss

    @State private var selectedRolls: Set<Int64> = []
    @State private var selectedPhotos: Set<String> = []
    @State private var isSyncing = false

    /// 决策 #30：仅已成片卷可选（拍摄中/冲扫中内容永不同步）。
    private var selectableRolls: [Roll] {
        library.rolls.filter { $0.status == "developed" }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("account.syncRolls") {
                    ForEach(selectableRolls, id: \.id) { roll in
                        Toggle(roll.name, isOn: rollBinding(roll.requireID))
                    }
                }
                Section("account.syncPhotos") {
                    ForEach(normalPhotos.photos, id: \.id) { photo in
                        Toggle(photo.createdAt.formatted(date: .abbreviated, time: .shortened),
                               isOn: photoBinding(photo.id))
                    }
                }
            }
            .navigationTitle("account.syncPickerTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // 对勾（见 TopBarButtons.swift）；旁白仍读「开始同步」
                    Button {
                        Task {
                            isSyncing = true
                            _ = try? await account.syncNow(
                                rollIDs: Array(selectedRolls), normalPhotoIDs: Array(selectedPhotos))
                            isSyncing = false
                            dismiss()
                        }
                    } label: {
                        ConfirmToolbarLabel(title: "account.syncStart")
                    }
                    .disabled(isSyncing || (selectedRolls.isEmpty && selectedPhotos.isEmpty))
                    .accessibilityIdentifier("account.syncStart")
                }
            }
        }
    }

    private func rollBinding(_ id: Int64) -> Binding<Bool> {
        Binding(get: { selectedRolls.contains(id) },
                set: { if $0 { selectedRolls.insert(id) } else { selectedRolls.remove(id) } })
    }

    private func photoBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { selectedPhotos.contains(id) },
                set: { if $0 { selectedPhotos.insert(id) } else { selectedPhotos.remove(id) } })
    }
}

// MARK: - 兑换码

private struct RedeemSheet: View {
    @Environment(AccountCenter.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("account.redeemPlaceholder", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                if let message {
                    Section {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("account.redeem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // 对勾（见 TopBarButtons.swift）；旁白仍读「兑换」
                    Button {
                        // 本地格式预检（无效不打网络）
                        guard RedemptionCodeFormat.isValid(code) else {
                            message = String(localized: "account.redeemInvalid")
                            return
                        }
                        // 真实兑换需服务端（E3 后置）：格式合法即可提交——失败给文案
                        message = String(localized: "account.redeemPending")
                    } label: {
                        ConfirmToolbarLabel(title: "account.redeemNow")
                    }
                    .accessibilityIdentifier("account.redeemNow")
                }
            }
        }
    }
}

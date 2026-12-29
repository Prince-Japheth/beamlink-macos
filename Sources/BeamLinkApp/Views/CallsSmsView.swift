import BeamCore
import BeamPlatform
import SwiftUI

public struct CallsSmsView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var phoneNumber = ""
    @State private var smsRecipient = ""
    @State private var smsBody = ""

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Form {
            if let call = viewModel.activeCall {
                Section("Active Call") {
                    HStack(spacing: 10) {
                        IconsaxIcon("call", size: 18)
                            .foregroundStyle(call.state == "ringing" ? .green : .blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(call.contactName?.isEmpty == false ? call.contactName! : (call.number.isEmpty ? "Unknown Caller" : call.number))
                                .font(.headline)
                            Text(call.state == "ringing" ? "Incoming call • \(call.number)" : "In call • \(call.number)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if call.state == "ringing" {
                            Button("Answer") {
                                viewModel.sendCallAction("answer")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .controlSize(.small)
                            Button("Decline") {
                                viewModel.sendCallAction("reject")
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)
                        } else {
                            Button("End Call") {
                                viewModel.sendCallAction("hangup")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Place Call on Android") {
                HStack(spacing: 8) {
                    TextField("Phone number", text: $phoneNumber)
                        .textFieldStyle(.roundedBorder)
                    Button("Call") {
                        let num = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !num.isEmpty else { return }
                        viewModel.sendCallAction("dial", number: num)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("Send SMS") {
                TextField("Recipient phone number", text: $smsRecipient)
                TextField("Message", text: $smsBody, axis: .vertical)
                    .lineLimit(2...4)
                HStack {
                    if let feedback = viewModel.lastFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Send SMS") {
                        viewModel.sendSms(to: smsRecipient, body: smsBody)
                        smsBody = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        smsRecipient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        smsBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }

            Section("Recent Incoming SMS") {
                if viewModel.recentSms.isEmpty {
                    Text("No SMS received yet. Grant Calls & SMS Sync in the Android app under Settings › Permissions & Control.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.recentSms) { sms in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sms.contactName?.isEmpty == false ? "\(sms.contactName!) (\(sms.sender))" : sms.sender)
                                    .font(.subheadline.weight(.semibold))
                                Text(sms.body)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Reply") {
                                smsRecipient = sms.sender
                            }
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }
}


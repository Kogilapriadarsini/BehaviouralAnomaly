import SwiftUI

struct AccountsScreen: View {
  @EnvironmentObject var bank: DemoBank
  @Binding var tab: BankTab
  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        BrandBar()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text("Hello, Alex").font(.system(.title, design: .serif, weight: .semibold))
                Text("Account summary").foregroundStyle(.secondary)
              }
              Spacer()
              NavigationLink {
                AnomalyScreen(monitor: bank.monitor)
              } label: {
                Image(systemName: "waveform.path.ecg").font(.title3).frame(width: 46, height: 46)
                  .background(.white, in: Circle())
                  .overlay(alignment: .topTrailing) {
                    Circle().fill(bank.monitoring ? .green : .gray).frame(width: 10, height: 10)
                      .padding(3)
                  }
              }.accessibilityLabel("Behavioral Anomaly")
            }
            VStack(spacing: 0) {
              HStack {
                VStack(alignment: .leading, spacing: 6) {
                  Text("Total available").font(.subheadline)
                  Text(bank.balances.values.reduce(0, +).dollars).font(.title.bold())
                    .monospacedDigit().minimumScaleFactor(0.6)
                }
                Spacer()
                Image(systemName: "mountain.2.fill").font(.largeTitle).foregroundStyle(
                  Color.bankGold)
              }.foregroundStyle(.white).padding(20).background(Color.bankRed)
              ForEach(Account.allCases) { account in
                NavigationLink {
                  AccountDetail(account: account)
                } label: {
                  HStack {
                    VStack(alignment: .leading, spacing: 6) {
                      Text(account.rawValue).font(.subheadline.weight(.medium))
                      Text("•••• \(account.suffix)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(bank.balances[account, default: 0].dollars).font(.headline)
                      .monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(
                      .secondary)
                  }.padding(18).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if account == .checking { Divider().padding(.leading, 18) }
              }
            }.background(.white).clipShape(RoundedRectangle(cornerRadius: 16)).shadow(
              color: .black.opacity(0.06), radius: 6, y: 3)
            HStack {
              ForEach(BankAction.allCases) { action in
                Button {
                  tab = .action(action)
                } label: {
                  VStack(spacing: 7) {
                    Image(systemName: action.symbol).font(.title3).frame(width: 46, height: 46)
                      .background(.white, in: Circle())
                    Text(action.rawValue).font(.subheadline.weight(.medium))
                  }.frame(maxWidth: .infinity)
                }
              }
            }
            Text("Recent activity").font(.title3.bold())
            VStack(spacing: 0) {
              ForEach(bank.activity.prefix(6)) { item in
                ActivityRow(item: item).padding(.vertical, 14)
                if item.id != bank.activity.prefix(6).last?.id { Divider() }
              }
            }.padding(.horizontal, 15).background(.white, in: RoundedRectangle(cornerRadius: 16))
          }.padding(18).frame(maxWidth: 650).frame(maxWidth: .infinity)
        }.background(Color.paper)
      }.toolbar(.hidden, for: .navigationBar)
    }
  }
}

private struct AccountDetail: View {
  @EnvironmentObject var bank: DemoBank
  let account: Account
  var body: some View {
    List {
      Section("•••• \(account.suffix)") {
        LabeledContent("Available balance", value: bank.balances[account, default: 0].dollars)
      }
      Section("Activity") {
        ForEach(bank.activity.filter { $0.account == account }) { ActivityRow(item: $0) }
      }
    }.navigationTitle(account.rawValue).navigationBarTitleDisplayMode(.inline)
  }
}

private struct ActivityRow: View {
  let item: Activity
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: item.symbol).frame(width: 36, height: 36).background(
        Color.paper, in: Circle())
      VStack(alignment: .leading, spacing: 4) {
        Text(item.title).font(.subheadline.weight(.medium))
        Text("\(item.date.formatted(.dateTime.month().day())) · •\(item.account.suffix)").font(
          .caption
        ).foregroundStyle(.secondary)
      }
      Spacer()
      Text(item.cents.dollars).font(.subheadline.weight(.semibold)).monospacedDigit()
        .foregroundStyle(item.cents > 0 ? Color(red: 0.03, green: 0.43, blue: 0.25) : Color.primary)
    }
  }
}

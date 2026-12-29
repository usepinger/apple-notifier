import PingerNotifierCore
import PingerNotifierUI
import SwiftUI

/// Read-only list of the user's monitored devices (Pinger clients). No editing: devices and
/// ping intervals are managed on usepinger.com, which the footer and Help menu link to.
struct DeviceListView: View {
    let deviceList: DeviceListViewModel
    let navigation: AppNavigation
    let activation: ActivationViewModel

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                DeviceListSections(viewModel: deviceList)

                Section {
                    HStack {
                        Link(AppCopy.Devices.manageOnWebsite, destination: AppCopy.websiteURL)
                        Spacer()
                        Button(AppCopy.Status.signOut, role: .destructive) {
                            Task { await activation.signOut() }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .onChange(of: navigation.focusedDeviceDocumentID, initial: true) { _, id in
                scroll(proxy, to: id)
            }
            .onChange(of: deviceList.devices) { _, _ in
                scroll(proxy, to: navigation.focusedDeviceDocumentID)
            }
        }
    }

    /// Scrolls to a clicked notification's device once it is in the list, then clears the focus.
    private func scroll(_ proxy: ScrollViewProxy, to id: String?) {
        guard let id, deviceList.devices.contains(where: { $0.id == id }) else { return }
        withAnimation { proxy.scrollTo(id, anchor: .top) }
        navigation.focusedDeviceDocumentID = nil
    }
}

#if DEBUG
#Preview("Devices") {
    let deviceList = DeviceListViewModel(provider: PreviewDeviceListProvider())
    deviceList.setOwner("preview-user")
    return DeviceListView(
        deviceList: deviceList,
        navigation: AppNavigation(),
        activation: .preview()
    )
    .frame(width: 520, height: 680)
}
#endif

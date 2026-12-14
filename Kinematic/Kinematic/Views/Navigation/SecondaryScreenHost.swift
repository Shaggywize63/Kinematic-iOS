import SwiftUI

struct SecondaryScreenHost: View {
    let route: ModalRoute
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var appState: KiniAppState
    
    var body: some View {
        Group {
            // Per-client SKU gate. Block sheets for any module the client hasn't purchased.
            if !route.route.isAvailable(for: Session.currentUser) {
                NavigationView {
                    VStack(spacing: 14) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 56))
                            .foregroundColor(.secondary)
                        Text("Module not enabled")
                            .font(.title3.bold())
                        Text("This feature isn't part of your account's plan. Contact your administrator to enable it.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: { dismiss() }) {
                                HStack(spacing: 4) { Image(systemName: "chevron.left"); Text("Close") }
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }
            } else if route.route == .camera {
                ImagePicker(image: $appState.capturedSelfie)
                    .ignoresSafeArea()
            } else {
                NavigationView {
                    Group {
                        switch route.route {
                        case .profile:
                            ProfileView()
                        case .broadcast:
                            BroadcastHubView()
                        case .learning:
                            LearningHubView()
                        case .settings:
                            SettingsView()
                        case .leaderboard:
                            LeaderboardView()
                        case .notifications:
                            NotificationsView()
                        case .crmHome:
                            CrmHomeMissionView()
                        case .plantVisit:
                            MergedVisitView()
                        case .grievance:
                            GrievanceView()
                        case .visitlog:
                            VisitLogView()
                        case .stock:
                            StockView()
                        case .sos:
                            SOSView()
                        case .activity:
                            ActivityFeedView()
                        case .leave:
                            LeaveHomeView()
                        case .expenses:
                            ExpenseClaimsView()
                        case .support:
                            SupportTicketsView()
                        case .timeline:
                            DayTimelineView()
                        case .notificationTarget:
                            if let target = route.target {
                                NotificationDestinationView(target: target)
                            } else {
                                NotificationsView()
                            }
                        case .camera:
                            EmptyView() // Handled above
                        case .orderHistory:
                            OrderHistoryView()
                        case .orderCart:
                            // Book Order with no outlet preselected: the outlet picker first, then the cart.
                            OrderOutletPickView()
                        case .dealerOrder:
                            // Dealer-direct order entry (the dealer is the customer, no outlet).
                            DealerOrderView()
                        case .orderReview:
                            // Reached only via NavigationLink from OrderCartView; placeholder for direct opens.
                            OrderHistoryView()
                        case .orderDetail:
                            OrderHistoryView()
                        case .paymentCollect:
                            PaymentCollectView(outletId: "", outletName: nil)
                        case .returns:
                            ReturnView(outletId: "", originalInvoiceId: "")
                        case .vanLoad:
                            VanLoadView()
                        case .distributorStock:
                            DistributorStockView()
                        case .damageLog:
                            DamageLogView()
                        case .stockBatches:
                            StockBatchesView()
                        case .incentives:
                            MyIncentivesView()
                        case .offers:
                            OffersView()
                        case .myHrms:
                            MyHrmsHomeView()
                        case .secondarySales:
                            // Secondary-sales lightweight UI ships in a follow-up patch.
                            ComingSoonView()
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: { dismiss() }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left")
                                    Text("Back")
                                }
                                .foregroundColor(.blue)
                            }
                        }
                    }
                }
            }
        }
    }
    }


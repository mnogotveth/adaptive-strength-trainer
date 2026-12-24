// Вкладка «Профиль»: правка анкеты, новая программа по анкете, проверка данных «Здоровья».
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ProfileScreen: View {
    @Environment(PlanStore.self) private var plan

    var body: some View {
        NavigationStack {
            Group {
                if let profile = plan.profile {
                    ProfileForm(saved: profile)
                }
            }
            // Свой заголовок внутри: у системного поле 16, а у содержимого 24.
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct ProfileForm: View {
    let saved: UserProfile
    @State private var draft: ProfileDraft
    @State private var confirmReset = false
    @Environment(PlanStore.self) private var plan

    init(saved: UserProfile) {
        self.saved = saved
        _draft = State(initialValue: ProfileDraft(saved))
    }

    private var hasChanges: Bool { draft != ProfileDraft(saved) }

    var body: some View {
        AirScroll(isTab: true) {
            ScreenHeader(title: "Профиль", subtitle: "Программу задают опыт и цель")
            if let problem = plan.problem { ProblemText(problem) }
            AboutFields(draft: $draft, title: "О себе")
            ExperienceFields(draft: $draft)
            AirSection(title: "Программа",
                       footer: hasChanges ? "Сначала сохраните анкету." : "После правки анкеты программа сама не меняется.") {
                LinkButton("Предложить программу заново") { confirmReset = true }
                    .disabled(hasChanges)
                    .confirmationDialog("Предложить программу заново?", isPresented: $confirmReset,
                                        titleVisibility: .visible) {
                        Button("Заменить", role: .destructive) {
                            plan.saveProgram(.suggested(experience: saved.experience, goal: saved.goal, now: Date()))
                        }
                    } message: {
                        Text("Дни и веса заменятся, веса начнутся с пустого грифа.")
                    }
            }
            AirSection(title: "Данные", footer: "Анкета не заменяет консультацию врача.") {
                NavigationLink {
                    HealthScreen()
                } label: {
                    LinkRow(title: "Данные «Здоровья»", subtitle: "Что приложение прочитало о сне и пульсе")
                }
                .buttonStyle(.plain)
            }
        }
        .keyboardDoneButton()
        .safeAreaInset(edge: .bottom) {
            if hasChanges {
                BottomBar(title: "Сохранить", reason: draft.aboutError(currentYear: ProfileDraft.currentYear)) {
                    if let profile = draft.profile(currentYear: ProfileDraft.currentYear) {
                        // Черновик собирается заново из сохранённого: «82,50» станет «82,5»,
                        // и кнопка «Сохранить» уйдёт.
                        if plan.saveProfile(profile) { draft = ProfileDraft(profile) }
                    }
                }
                .airBottomBar()
            }
        }
    }
}

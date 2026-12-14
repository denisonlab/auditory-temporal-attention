# Wang, Conroy, & Denison — Temporal cueing improves auditory perception
# with no evidence for attentional tradeoffs (Cognition).

library(tidyverse)
library(lme4)
library(car)
library(fitdistrplus)
library(statmod)
library(emmeans)
library(BayesFactor)

data_dir <- "../data"
read_data <- function(filename) read.csv(file.path(data_dir, filename))

# Data preparation --------------------------------------------------------
# target: 1 = T1, 2 = T2; validity: 1 = valid, 2 = invalid, 3 = neutral.
# axis indexes the queried target's central frequency.
# Shared subject IDs across Experiments 1 and 2 are deliberately retained.
prepare <- function(data, experiment) {
  data$expt <- experiment
  data$universalID <- factor(data$universalID)
  data$axis <- factor(data$axis)
  data$target <- factor(data$target)
  data$validity <- factor(data$validity)
  # Exclude trials with RT > 60 s and log-transform retained RTs.
  data %>%
    filter(rxntime <= 60) %>%
    mutate(log_rxntime = log(rxntime))
}

raw_e1 <- read_data("RStudio_input_alls_expt1_ta-auditory_20230920.csv")
raw_e2 <- read_data("RStudio_input_alls_expt2_ta-auditory_20230920.csv")
raw_e3 <- read_data("RStudio_input_alls_expt3_ta-auditory_20260818.csv")
raw_e3 <- subset(raw_e3, abortedTrial == 0 & !is.na(accuracy))
raw_e3$universalID <- factor(raw_e3$subjectNumber)
raw_e3$rxntime <- raw_e3$rtResponseAllowed  # RT from go cue (Section 5.1.5)
raw_e3$axis <- ifelse(raw_e3$target == 1, raw_e3$targetAxisT1, raw_e3$targetAxisT2)

data_e1 <- prepare(raw_e1, "aud-e1")
data_e2 <- prepare(raw_e2, "aud-e2")
data_e3 <- prepare(raw_e3, "aud-e3")
data_both <- bind_rows(data_e1, data_e2)
data_all3 <- bind_rows(data_e1, data_e2, data_e3)
data_all3$expt <- factor(data_all3$expt)

# Average within each frequency first, then across frequencies, as originally.
condition_means <- function(data) {
  data %>%
    group_by(universalID, axis, target, validity, expt) %>%
    summarise(accuracy = mean(accuracy), rxntime = mean(rxntime), .groups = "drop") %>%
    group_by(universalID, target, validity, expt) %>%
    summarise(accuracy = mean(accuracy), rxntime = mean(rxntime), .groups = "drop")
}
data_e1_g_ave <- condition_means(data_e1)
data_e2_g_ave <- condition_means(data_e2)
data_e3_g_ave <- condition_means(data_e3)
data_both_g_ave <- bind_rows(data_e1_g_ave, data_e2_g_ave)
data_all3_g_ave <- bind_rows(data_e1_g_ave, data_e2_g_ave, data_e3_g_ave)
data_both_g_ave$expt <- factor(data_both_g_ave$expt)
data_all3_g_ave$expt <- factor(data_all3_g_ave$expt)

# Shared trial-level modeling procedures ---------------------------------
# Binomial GLMM (logit link) for accuracy; LMM for log RT.
# Type II Wald chi-square tests; subject-specific random intercepts.
# Pairwise tests are separate fits to the relevant two validity conditions.
validity_pairs <- list(vi = c(1, 2), vn = c(1, 3), ni = c(2, 3))
fit_trial <- function(data, predictors) {
  acc <- glmer(as.formula(paste("accuracy ~", predictors, "+ (1|universalID)")),
               data = data, family = binomial)
  rt <- lmer(as.formula(paste("log_rxntime ~", predictors, "+ (1|universalID)")),
             data = data)
  list(acc = acc, rt = rt, acc_anova = car::Anova(acc), rt_anova = car::Anova(rt))
}
run_trial_models <- function(data, combined = FALSE, pairwise = TRUE) {
  all_predictors <- if (combined) "validity * target * expt" else "validity * target"
  target_predictors <- if (combined) "validity * expt" else "validity"
  results <- list(all = fit_trial(data, all_predictors))
  for (t in 1:2) {
    target_data <- subset(data, target == t)
    results[[paste0("t", t)]] <- fit_trial(target_data, target_predictors)
    if (pairwise) {
      for (pair in names(validity_pairs)) {
        pair_data <- subset(target_data, validity %in% validity_pairs[[pair]])
        results[[paste0("t", t, "_", pair)]] <- fit_trial(pair_data, target_predictors)
      }
    }
  }
  results
}
print_trial <- function(results) {
  for (nm in names(results)) {
    cat("\n", nm, "— accuracy\n")
    print(results[[nm]]$acc_anova)
    cat("\n", nm, "— log RT\n")
    print(results[[nm]]$rt_anova)
  }
}

# 2. Experiment 1 --------------------------------------------------------
# 2.1.5. RT distribution comparison (same four maximum-likelihood fits).
rt_fit <- function(data) {
  fits <- list(Gaussian = fitdist(data$rxntime, "norm"),
               Gamma = fitdist(data$rxntime, "gamma"),
               Inverse_Gaussian = fitdist(data$rxntime, "invgauss"),
               Lognormal = fitdist(data$rxntime, "lnorm"))
  tibble(Distribution = names(fits), AIC = sapply(fits, AIC), BIC = sapply(fits, BIC))
}
aic_bic_results <- data_all3 %>%
  group_by(universalID, expt) %>%
  group_modify(~ rt_fit(.x)) %>%
  ungroup()
print(aic_bic_results %>% group_by(Distribution) %>%
        summarise(Average_AIC = mean(AIC), Average_BIC = mean(BIC)))

# 2.2. Accuracy and reaction time.
results_e1 <- run_trial_models(data_e1)
print_trial(results_e1)

# 3. Experiment 2 --------------------------------------------------------
# 3.2.1. Average threshold sweep slope (across sessions).
thresholds <- read_data("thresholds_with_averages.csv")
thresholds_long <- rbind(
  data.frame(universalID = thresholds$SubjectNum, Experiment = "aud-e1", AvgThreshold = thresholds$Avg_Exp1),
  data.frame(universalID = thresholds$SubjectNum, Experiment = "aud-e2", AvgThreshold = thresholds$Avg_Exp2)
)
thresholds_long <- thresholds_long[!is.na(thresholds_long$AvgThreshold), ]
thresholds_long$Experiment <- factor(thresholds_long$Experiment)
model_thresholds <- lmer(AvgThreshold ~ Experiment + (1|universalID), data = thresholds_long)
print(car::Anova(model_thresholds))

# 3.2.2–3.2.3. Accuracy and reaction time.
results_e2 <- run_trial_models(data_e2)
print_trial(results_e2)

# 4. Feature uncertainty × temporal attention ---------------------------
# 4.2.1. Combined Experiments 1 and 2 (experiment included as a factor).
results_both <- run_trial_models(data_both, combined = TRUE, pairwise = FALSE)
print_trial(results_both)

# Compare E1 axes 2 and 3 (1053, 1386 Hz) with both E2 frequencies.
data_e1_easy_vs_e2 <- bind_rows(
  filter(data_e1, as.numeric(as.character(axis)) %in% c(2, 3)), data_e2)
data_e1_easy_vs_e2$expt <- factor(data_e1_easy_vs_e2$expt, levels = c("aud-e1", "aud-e2"))
results_easy <- fit_trial(data_e1_easy_vs_e2, "expt + validity * target")
print_trial(list(easiest_frequencies = results_easy))

# Bayes factors on participant-condition accuracy averages, not trial data.
bf_compare <- function(data, full, reduced) {
  h1 <- lmBF(full, data = data, whichRandom = "universalID", progress = TRUE)
  h0 <- lmBF(reduced, data = data, whichRandom = "universalID", progress = TRUE)
  h1 / h0
}
bf_e1_e2_interaction <- bf_compare(data_both_g_ave,
  accuracy ~ validity + expt + target + validity:expt + universalID,
  accuracy ~ validity + expt + target + universalID)
print(bf_e1_e2_interaction)

# 5. Experiment 3 --------------------------------------------------------
results_e3 <- run_trial_models(data_e3)
print_trial(results_e3)

# 6. Combined results ----------------------------------------------------
# 6.2.1 and Table 1. Full experiment-by-validity-by-target models;
# target-specific models and two-level validity comparisons retain expt.
results_all3 <- run_trial_models(data_all3, combined = TRUE)
print_trial(results_all3)
Table1_accuracy <- results_all3$all$acc_anova
Table1_logRT <- results_all3$all$rt_anova
print(Table1_accuracy)
print(Table1_logRT)

# Equivalence tests on the response probability scale (±2.5 percentage points).
validity_contrasts_named <- list(
  "V - I" = c("1" = 1, "2" = -1, "3" = 0),
  "V - N" = c("1" = 1, "2" = 0, "3" = -1),
  "N - I" = c("1" = 0, "2" = -1, "3" = 1))
run_equivalence <- function(model, contrasts) {
  emm <- emmeans(model, ~ validity, type = "response", weights = "proportional")
  emm_resp <- regrid(emm, transform = "response")
  con <- contrast(emm_resp, method = contrasts, adjust = "none")
  summary(test(con, side = "equivalence", delta = 0.025),
          infer = c(TRUE, TRUE), level = 0.90)
}
tost_t1 <- run_equivalence(results_all3$t1$acc, validity_contrasts_named["V - N"])
tost_t2 <- run_equivalence(results_all3$t2$acc, validity_contrasts_named)
print(tost_t1)
print(tost_t2)

# Bayes factor: T1 valid vs neutral (explicit original comparison).
bf_t1_vn <- bf_compare(subset(data_all3_g_ave, target == 1 & validity %in% c(1, 3)),
  accuracy ~ validity + expt + universalID,
  accuracy ~ expt + universalID)
print(bf_t1_vn)

# Bayes factor: overall effect of validity on T2, controlling for experiment.
bf_t2_validity <- bf_compare(subset(data_all3_g_ave, target == 2),
                             accuracy ~ validity + expt + universalID,
                             accuracy ~ expt + universalID)
print(bf_t2_validity)

# 7. Auditory versus visual temporal attention ----------------------------
# 7.1.1. Visual data from Denison et al. (2017), Experiment 1.
datavis <- read_data("TemporalAttention_E0_cb_AllData.csv")
datavis$subject <- datavis$subject + 1000
names(datavis)[names(datavis) == "early.late"] <- "target"
names(datavis)[names(datavis) == "RT"] <- "rxntime"
names(datavis)[names(datavis) == "subject"] <- "universalID"
datavis$target <- factor(datavis$target,
                         levels = c("early", "late"),
                         labels = c("1", "2"))
datavis$validity <- factor(datavis$validity,
                           levels = c("valid", "invalid", "neutral"),
                           labels = c("1", "2", "3"))
datavis$expt <- factor("visual")
datavis$universalID <- factor(datavis$universalID)
datavis$contrast <- factor(datavis$contrast)

# Original positional averaging across the 64 and 100 contrast conditions.
datavis_contrast64 <- subset(datavis, contrast == 64)
datavis_contrast100 <- subset(datavis, contrast == 100)
keys <- c("universalID", "target", "validity")
stopifnot(nrow(datavis_contrast64) == nrow(datavis_contrast100),
          all(vapply(keys, function(k) identical(as.character(datavis_contrast64[[k]]),
                                                 as.character(datavis_contrast100[[k]])), logical(1))))
datavis_g_ave <- datavis_contrast64
datavis_g_ave$accuracy <- (datavis_contrast64$accuracy + datavis_contrast100$accuracy) / 2
datavis_g_ave$rxntime <- (datavis_contrast64$rxntime + datavis_contrast100$rxntime) / 2
datavis_g_ave <- subset(datavis_g_ave, select = -contrast)

condition_av <- bind_rows(
  dplyr::select(data_all3_g_ave, universalID, expt, target, validity, accuracy, rxntime),
  dplyr::select(datavis_g_ave, universalID, expt, target, validity, accuracy, rxntime))

# 7.2.1. Final original condition-average modality model (expt_av).
# Retain separate experiment-condition rows for overlapping auditory subjects
condition_av <- condition_av %>% mutate(expt_av = factor(
  if_else(expt == "visual", "vis", "aud"), levels = c("aud", "vis")))
modality_models <- list()
for (dv in c("rxntime", "accuracy")) {
  for (t in c("all", "1", "2")) {
    d <- if (t == "all") condition_av else subset(condition_av, target == t)
    rhs <- if (t == "all") "expt_av * target * validity" else "expt_av * validity"
    nm <- paste(dv, t, sep = "_")
    modality_models[[nm]] <- lmer(as.formula(paste(dv, "~", rhs, "+ (1|universalID)")), data = d)
    cat("\n", nm, "\n")
    print(car::Anova(modality_models[[nm]]))
  }
}

# Target-specific valid–invalid difference-score comparisons.
# Preserve original V - I sign for both outcomes in the fitted models;
# reverse RT sign only for Figure 5a (I - V), as in the paper.
condition_diffs <- condition_av %>%
  filter(validity %in% c(1, 2)) %>%
  group_by(universalID, target, expt) %>%
  summarise(accuracy_diff = accuracy[validity == 1] - accuracy[validity == 2],
            rxntime_diff = rxntime[validity == 1] - rxntime[validity == 2], .groups = "drop")
comparisons <- list(c("aud-e1", "visual"), c("aud-e2", "visual"), c("aud-e3", "visual"),
                    c("aud-e1", "aud-e2"), c("aud-e1", "aud-e3"), c("aud-e2", "aud-e3"))
difference_models <- list()
for (t in 1:2) {
  for (levels_expt in comparisons) {
    d <- subset(condition_diffs, target == t & expt %in% levels_expt)
    d$expt <- factor(d$expt, levels = levels_expt)
    for (dv in c("rxntime_diff", "accuracy_diff")) {
      nm <- paste(dv, paste(levels_expt, collapse = "_vs_"), paste0("t", t), sep = "_")
      # Use LMM only when there are repeated subject IDs.
      difference_models[[nm]] <- if (nrow(d) > length(unique(d$universalID))) {
        lmer(as.formula(paste(dv, "~ expt + (1|universalID)")), data = d)
      } else {
        lm(as.formula(paste(dv, "~ expt")), data = d)
      }
      cat("\n", nm, "\n")
      print(car::Anova(difference_models[[nm]]))
    }
  }
}
import numpy as np
import joblib as jl
import pandas as pd 
import matplotlib.pyplot as plt 
from sklearn.model_selection import train_test_split
from sklearn.neural_network import MLPClassifier
from sklearn.preprocessing import StandardScaler

eeg = pd.read_csv("core/src/emotions.csv")

scaler = StandardScaler()

label_values = {
  "POSITIVE": 0,
  "NEGATIVE": 1,
  "NEUTRAL": 2,
}
values = eeg.iloc[:,:-1]
labels = eeg.iloc[:,-1].map(label_values)


training_values,test_values,training_labels,test_labels = train_test_split(
    values,
    labels, 
    test_size = 0.2,
    random_state=42,
    stratify=labels
)    

scaled_training_values = scaler.fit_transform(training_values)
scaled_test_values = scaler.transform(test_values)
jl.dump(scaler, "scaler.pkl")

jl.dump(test_values,"test_values.pkl")
jl.dump(test_labels,"test_labels.pkl")

model = MLPClassifier(hidden_layer_sizes=(256, 64), max_iter=50,random_state=42)
model.fit(scaled_training_values, training_labels)

accuracy = model.score(scaled_test_values, test_labels)
print(f"Test accuracy: {accuracy:.4f}")

sample_probs = model.predict_proba(scaled_test_values[:1])
print("Sample probabilities [POS, NEG, NEU]:", sample_probs[0])

jl.dump(model, "eeg_model.pkl")











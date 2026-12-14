import joblib as jl
import pandas as pd
import numpy as np
import time
from pythonosc.udp_client import SimpleUDPClient


ip = "127.0.0.1"


client = SimpleUDPClient(ip, 57120)  
client_2  = SimpleUDPClient(ip, 12000)


mod = jl.load("eeg_model.pkl")
scale = jl.load("scaler.pkl")

test_values = jl.load("test_values.pkl")
test_labels = jl.load("test_labels.pkl")

pos_all = test_values[test_labels == 0]
neg_all = test_values[test_labels == 1]
neu_all = test_values[test_labels == 2]

blocks = []
for i in range(3):
    start = i * 40
    end = (i + 1) * 40
    pos = pos_all.iloc[start:end]
    neg = neg_all.iloc[start:end]
    neu = neu_all.iloc[start:end]
    blocks.extend([pos, neg, neu])

values = pd.concat(blocks)
print(len(values))

avg = np.array([0.3,0.3,0.4])
a= 0.25

for element in range(len(values)):
    row = values.iloc[element:element+1]
    scaled = scale.transform(row)
    result = mod.predict_proba(scaled)[0]
    res = np.argmax(result);
    if res == 0: 
        res = 'POSITIVE' 
    elif res == 1: 
        res = 'NEGATIVE'
    else: res = 'NEUTRAL'
    avg = avg*(1-a) + result*a
    print(avg)
    client.send_message("/eeg/state", avg.tolist())
    client_2.send_message("/eeg/state", avg.tolist())
    client_2.send_message("/eeg/label", res)
    time.sleep(0.25)







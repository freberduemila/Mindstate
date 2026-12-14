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

pos = test_values[test_labels==0].iloc[:40]
neg = test_values[test_labels==1].iloc[:40]
neu = test_values[test_labels==2].iloc[:40]

values = pd.concat([pos,neg,neu])

avg = np.array([0.3,0.3,0.4])
a= 0.1

for element in range(len(values)):
    row = values.iloc[element:element+1]
    scaled = scale.transform(row)
    result = mod.predict_proba(scaled)[0]
    avg = avg*(1-a) + result*a
    print(avg)
    client.send_message("/eeg/state", avg.tolist()) 
    client_2.send_message("/eeg/state", avg.tolist()) 
    time.sleep(0.25)







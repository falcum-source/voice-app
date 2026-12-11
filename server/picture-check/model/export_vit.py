# Exports Marqo/nsfw-image-detection-384 to ONNX for the picture check (see README.md): python3 export_vit.py out.onnx
import timm, torch, sys
m = timm.create_model("hf_hub:Marqo/nsfw-image-detection-384", pretrained=True).eval()
class W(torch.nn.Module):
    def __init__(s, m): super().__init__(); s.m = m
    def forward(s, x):  # x: 1x384x384x3 values 0..1 (each byte / 255, as for the old model), RGB (as sharp gives them)
        x = (x.permute(0, 3, 1, 2) - 0.5) / 0.5
        return s.m(x).softmax(-1)  # [NSFW, SFW]
torch.onnx.export(W(m), torch.zeros(1, 384, 384, 3), sys.argv[1], input_names=["pixels"], output_names=["scores"], opset_version=17, dynamo=False)
